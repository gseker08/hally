using Hally.Api.Common;
using Hally.Domain.Messaging;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.SignalR;

namespace Hally.Api.Features.Messages;

/// <summary>A new message, as seen by one recipient: <c>ChatKey</c> is the key that recipient uses for the chat
/// ("family", or the other adult's id).</summary>
public record ChatMessageEvent(Guid FamilyId, string ChatKey, MessageDto Message);

/// <summary>The sender deleted a message; apps drop it from the open chat (and the album).</summary>
public record ChatMessageDeletedEvent(Guid FamilyId, string ChatKey, Guid MessageId);

/// <summary>Methods the server calls on connected apps (strongly typed, so a typo is a compile error).</summary>
public interface IChatClient
{
    Task MessageReceived(ChatMessageEvent e);

    Task MessageDeleted(ChatMessageDeletedEvent e);

    /// <summary>A child's screen time timer started, stopped or changed (see ScreenTime feature).</summary>
    Task ScreenTimeChanged(ScreenTime.ScreenTimeEvent e);

    /// <summary>A medication or one of its doses changed; apps reload the medication list.</summary>
    Task MedicationChanged(Medications.MedicationEvent e);

    /// <summary>The family's shopping list changed; apps reload it.</summary>
    Task ShoppingChanged(Shopping.ShoppingEvent e);

    /// <summary>A child fell asleep, woke up, or a sleep was added or removed; apps reload.</summary>
    Task SleepChanged(Sleep.SleepEvent e);

    /// <summary>A child's feeds changed; apps reload.</summary>
    Task FeedingChanged(Feeding.FeedingEvent e);

    /// <summary>A child's homework/reading timer or goal changed; apps reload.</summary>
    Task StudyChanged(Study.StudyEvent e);

    /// <summary>Chores, rewards or a child's stars changed; apps reload.</summary>
    Task PointsChanged(Points.PointsEvent e);

    /// <summary>Habits or their checks changed; apps reload.</summary>
    Task HabitsChanged(Habits.HabitsEvent e);

    /// <summary>The school run plan or a done tap changed; apps reload.</summary>
    Task DutiesChanged(Duties.DutiesEvent e);

    /// <summary>Expenses or settlements changed; apps reload.</summary>
    Task ExpensesChanged(Expenses.ExpensesEvent e);

    Task HealthChanged(Health.HealthEvent e);

    /// <summary>Exams were added, changed or got a result; apps reload.</summary>
    Task ExamsChanged(Exams.ExamsEvent e);

    Task SchoolChanged(School.SchoolEvent e);

    /// <summary>A call rang, someone joined or left, or it ended (see Calls feature).</summary>
    Task CallChanged(Calls.CallEvent e);

    /// <summary>Someone's position, sharing or the family's places changed; open maps reload.</summary>
    Task LocationChanged(Location.LocationEvent e);

    /// <summary>A caregiver's suggestion was added, approved, rejected or taken back; apps reload "Onay bekliyor".</summary>
    Task ChangesChanged(Approvals.ChangesEvent e);
}

/// <summary>
/// Live channel at <c>/hubs/chat</c> for chat messages and other family events (screen time, medications, shopping list, sleep, feeding, study, stars, habits, school run, expenses). Apps only listen: sending still goes through the REST API,
/// which validates, stores and then announces the message here. Every connection joins its user's group, so all
/// of a person's devices get the event. The JWT comes in the <c>access_token</c> query string (WebSockets cannot
/// send headers from browsers and most mobile clients), see Program.cs.
/// </summary>
[Authorize]
public class ChatHub : Hub<IChatClient>
{
    public const string Path = "/hubs/chat";

    public static string UserGroup(Guid userId) => $"user:{userId:N}";

    public override async Task OnConnectedAsync()
    {
        await Groups.AddToGroupAsync(Context.ConnectionId, UserGroup(Context.User!.UserId()));
        await base.OnConnectedAsync();
    }
}

/// <summary>Announces stored messages to the connected apps of everyone in the chat, the sender's other devices included.
/// Best effort: an app that is offline catches up through the REST API (and push).</summary>
public class ChatRealtime(IHubContext<ChatHub, IChatClient> hub, ILogger<ChatRealtime> logger)
{
    public async Task MessageSentAsync(Guid familyId, MessageThread thread, MessageDto message, IEnumerable<Guid> participants)
    {
        try
        {
            foreach (var userId in participants)
            {
                await hub.Clients.Group(ChatHub.UserGroup(userId)).MessageReceived(new ChatMessageEvent(familyId, KeyFor(thread, userId), message));
            }
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Realtime chat event failed");
        }
    }

    public async Task MessageDeletedAsync(Guid familyId, MessageThread thread, Guid messageId, IEnumerable<Guid> participants)
    {
        try
        {
            foreach (var userId in participants)
            {
                await hub.Clients.Group(ChatHub.UserGroup(userId)).MessageDeleted(new ChatMessageDeletedEvent(familyId, KeyFor(thread, userId), messageId));
            }
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Realtime chat event failed");
        }
    }

    /// <summary>The key <paramref name="userId"/> uses for the chat: "family", "child:{childId}", or the other adult's id.</summary>
    public static string KeyFor(MessageThread thread, Guid userId) => thread.Kind switch
    {
        MessageThreadKind.Family => MessageThread.FamilyKey,
        MessageThreadKind.Child => ChildChatKey(thread.ChildId!.Value),
        _ => (thread.UserA == userId ? thread.UserB : thread.UserA).ToString()!,
    };

    public const string ChildPrefix = "child:";

    public static string ChildChatKey(Guid childId) => $"{ChildPrefix}{childId}";
}
