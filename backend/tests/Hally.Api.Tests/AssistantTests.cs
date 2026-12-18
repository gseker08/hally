using System.Net;
using System.Net.Http.Json;
using FluentAssertions;
using Hally.Infrastructure.Ai;

namespace Hally.Api.Tests;

public record ChatMessageBody(Guid Id, string Role, string Content, List<Guid> ProposalIds, bool Fallback);
public record ProposalPayloadBody(string Title, string? Date, string? Time, List<string> NeedsInfo);
public record ChatProposalBody(Guid Id, string Kind, string Status, ProposalPayloadBody Payload);
public record AssistantReplyBody(Guid ConversationId, ChatMessageBody Reply, List<ChatProposalBody> Proposals, List<TaskBody>? TaskSuggestions = null);

/// <summary>Uses the shared fake chat model, so these tests run one at a time inside the collection.</summary>
[Collection(ApiCollection.Name)]
public class AssistantTests(HallyApiFactory api)
{
    private async Task<(HttpClient Client, Guid FamilyId)> Family()
    {
        var client = await api.SignInAsync($"{Guid.NewGuid():N}@example.com", "Ayşe");
        var family = (await (await client.PostIdempotentAsync("/api/v1/families", new { name = "Yılmaz", timeZoneId = "Europe/Istanbul" })).Content.ReadFromJsonAsync<FamilyBody>())!;
        return (client, family.Id);
    }

    private static Task<HttpResponseMessage> Say(HttpClient c, Guid familyId, string text, Guid? conversationId = null) =>
        c.PostIdempotentAsync($"/api/v1/families/{familyId}/assistant/messages", new { conversationId, text });

    private DateTimeOffset LocalTomorrowAt(int hour)
    {
        var istanbul = TimeZoneInfo.FindSystemTimeZoneById("Europe/Istanbul");
        var tomorrow = TimeZoneInfo.ConvertTime(api.Clock.GetUtcNow(), istanbul).Date.AddDays(1);
        return new DateTimeOffset(tomorrow.AddHours(hour), istanbul.GetUtcOffset(tomorrow));
    }

    [Fact]
    public async Task Read_tools_only_see_the_callers_family_and_history_is_kept()
    {
        var (owner, familyId) = await Family();
        var (other, otherFamily) = await Family();
        await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/tasks", new { title = "Kırmızı tişört", dueAt = LocalTomorrowAt(8), allDay = false });
        await other.PostIdempotentAsync($"/api/v1/families/{otherFamily}/tasks", new { title = "BAŞKA AİLENİN SIRRI", dueAt = LocalTomorrowAt(8), allDay = false });

        string? toolResult = null;
        api.Chat.Respond = messages =>
        {
            var tool = messages.LastOrDefault(m => m.Role == "tool");
            if (tool is null)
            {
                return new ChatCompletion(null, [new ChatToolCall("c1", "list_tasks", """{"state":"open"}""")], 100, 10);
            }

            toolResult = tool.Content;
            return new ChatCompletion("Yarın Kırmızı tişört lazım.", [], 150, 20);
        };
        try
        {
            var res = await Say(owner, familyId, "Yarın ne lazım?");
            res.StatusCode.Should().Be(HttpStatusCode.OK);
            var reply = (await res.Content.ReadFromJsonAsync<AssistantReplyBody>())!;
            reply.Reply.Content.Should().Be("Yarın Kırmızı tişört lazım.");
            reply.Reply.Fallback.Should().BeFalse();
            toolResult.Should().Contain("Kırmızı tişört").And.NotContain("SIRRI");

            await Say(owner, familyId, "Teşekkürler", reply.ConversationId);
            api.Chat.Calls.Last().Select(m => m.Content).Should().Contain(["Yarın ne lazım?", "Yarın Kırmızı tişört lazım.", "Teşekkürler"]);

            var history = await owner.GetFromJsonAsync<List<ChatMessageBody>>($"/api/v1/families/{familyId}/assistant/conversations/{reply.ConversationId}/messages");
            history!.Select(m => m.Role).Should().Equal("User", "Assistant", "User", "Assistant");
            (await other.GetAsync($"/api/v1/families/{otherFamily}/assistant/conversations/{reply.ConversationId}/messages")).StatusCode.Should().Be(HttpStatusCode.NotFound);
            (await Say(other, otherFamily, "merhaba", reply.ConversationId)).StatusCode.Should().Be(HttpStatusCode.NotFound);
        }
        finally
        {
            api.Chat.Respond = _ => throw new AiUnavailableException("reset");
        }
    }

    [Fact]
    public async Task Suggestions_become_pending_proposals_with_server_resolved_dates()
    {
        var (owner, familyId) = await Family();
        api.Chat.Respond = messages => messages.Any(m => m.Role == "tool")
            ? new ChatCompletion("Ekledim, onayını bekliyor.", [], 0, 0)
            : new ChatCompletion(null,
            [
                // The model claims a wrong date; the server trusts the user's words ("yarın").
                new ChatToolCall("p1", "propose_event", """{"title":"Diş hekimi","dateText":"yarın saat 9'da","date":"2030-01-01","time":"09:00"}"""),
                new ChatToolCall("p2", "propose_event", """{"title":"Diş hekimi","dateText":"yarın saat 9'da"}"""),
            ], 0, 0);
        try
        {
            var reply = (await (await Say(owner, familyId, "Yarın saat 9'da diş hekimi randevusu ekle")).Content.ReadFromJsonAsync<AssistantReplyBody>())!;
            var tomorrow = LocalTomorrowAt(9);
            reply.Proposals.Should().ContainSingle("the same suggestion twice is one proposal");
            var p = reply.Proposals[0];
            (p.Kind, p.Status, p.Payload.Date, p.Payload.Time).Should().Be(("CreateEvent", "Pending", tomorrow.ToString("yyyy-MM-dd"), "09:00"));
            reply.Reply.ProposalIds.Should().Equal(p.Id);

            var pending = await owner.GetFromJsonAsync<List<ChatProposalBody>>($"/api/v1/families/{familyId}/proposals?status=pending");
            pending!.Should().Contain(x => x.Id == p.Id);
            (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/proposals/{p.Id}/approve", new { })).StatusCode.Should().Be(HttpStatusCode.OK);
        }
        finally
        {
            api.Chat.Respond = _ => throw new AiUnavailableException("reset");
        }
    }

    [Fact]
    public async Task A_time_given_afterwards_lands_on_the_waiting_suggestion()
    {
        var (owner, familyId) = await Family();
        var arguments = "";
        api.Chat.Respond = messages => messages[^1].Role == "tool"
            ? new ChatCompletion("Onayını bekliyor.", [], 0, 0)
            : new ChatCompletion(null, [new ChatToolCall("p1", "propose_event", arguments)], 0, 0);
        async Task<ChatProposalBody> Ask(string text, string args)
        {
            arguments = args;
            return (await (await Say(owner, familyId, text)).Content.ReadFromJsonAsync<AssistantReplyBody>())!.Proposals.Should().ContainSingle().Subject;
        }

        try
        {
            var first = await Ask("yarın göz doktoru ekle", """{"title":"Göz doktoru","dateText":"yarın"}""");
            first.Payload.Time.Should().BeNull();

            var second = await Ask("yarın göz doktoru saat 15 olsun", """{"title":"Göz doktoru","dateText":"yarın","time":"15:00"}""");
            (second.Id, second.Payload.Time).Should().Be((first.Id, "15:00"));

            var third = await Ask("yarın göz doktoru ekle", """{"title":"Göz doktoru","dateText":"yarın"}""");
            (third.Id, third.Payload.Time).Should().Be((first.Id, "15:00"), "repeating the request without a time keeps the one already given");
        }
        finally
        {
            api.Chat.Respond = _ => throw new AiUnavailableException("reset");
        }
    }

    [Fact]
    public async Task A_repeating_suggestion_becomes_a_weekly_series_when_approved()
    {
        var (owner, familyId) = await Family();
        api.Chat.Respond = messages => messages.Any(m => m.Role == "tool")
            ? new ChatCompletion("Her cumartesi için ekledim, onayını bekliyor.", [], 0, 0)
            : new ChatCompletion(null,
                [new ChatToolCall("p1", "propose_event", """{"title":"Yüzme","dateText":"cumartesi","time":"11:30","repeat":"weekly"}""")], 0, 0);
        try
        {
            var reply = (await (await Say(owner, familyId, "her hafta cumartesi yüzme 11:30")).Content.ReadFromJsonAsync<AssistantReplyBody>())!;
            var proposal = reply.Proposals.Should().ContainSingle().Subject;
            (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/proposals/{proposal.Id}/approve", new { })).StatusCode.Should().Be(HttpStatusCode.OK);

            var first = DateTimeOffset.Parse($"{proposal.Payload.Date}T11:30:00+03:00");
            var events = await owner.GetFromJsonAsync<List<RepeatingEventBody>>(
                $"/api/v1/families/{familyId}/events?from={Uri.EscapeDataString(first.AddMinutes(-1).ToString("O"))}&to={Uri.EscapeDataString(first.AddDays(21).ToString("O"))}");
            events!.Select(e => e.StartsAt).Should().Equal(first, first.AddDays(7), first.AddDays(14));
            events.Should().OnlyContain(e => e.Repeat == "Weekly" && e.Title == "Yüzme");
        }
        finally
        {
            api.Chat.Respond = _ => throw new AiUnavailableException("reset");
        }
    }

    [Fact]
    public async Task Without_ai_day_questions_are_answered_from_family_data()
    {
        var (owner, familyId) = await Family();
        await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/events", new { title = "Okul gezisi", startsAt = LocalTomorrowAt(9), allDay = false });
        await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/tasks",
            new { title = "Beslenme çantası", notes = "Gerekenler: kırmızı tişört, şapka", dueAt = LocalTomorrowAt(7), allDay = false });

        var reply = (await (await Say(owner, familyId, "Yarın ne lazım?")).Content.ReadFromJsonAsync<AssistantReplyBody>())!;
        reply.Reply.Fallback.Should().BeTrue();
        reply.Reply.Content.Should().StartWith("Yarın:").And.Contain("Okul gezisi (09:00)").And.Contain("Beslenme çantası (07:00)")
            .And.Contain("Hazırlanacaklar: kırmızı tişört, şapka");

        var other = (await (await Say(owner, familyId, "Bir şiir yaz")).Content.ReadFromJsonAsync<AssistantReplyBody>())!;
        other.Reply.Content.Should().Contain("çevrimdışı");
    }

    [Theory]
    [InlineData("her hafta cumartesi yüzme 11:30")]
    [InlineData("Cuma dişçi randevusu ekle")]
    public async Task Without_ai_add_requests_are_not_answered_as_day_questions(string text)
    {
        var (owner, familyId) = await Family();

        var reply = (await (await Say(owner, familyId, text)).Content.ReadFromJsonAsync<AssistantReplyBody>())!;

        reply.Reply.Fallback.Should().BeTrue();
        reply.Reply.Content.Should().Contain("ekleyemiyorum").And.NotContain("planlanmış bir şey yok");
    }

    [Fact]
    public async Task Complete_task_only_suggests_open_tasks_of_the_callers_family_and_completes_nothing()
    {
        var (owner, familyId) = await Family();
        var (other, otherFamily) = await Family();
        var bag = (await (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/tasks", new { title = "Yüzme çantasını hazırla", dueAt = LocalTomorrowAt(8), allDay = false }))
            .Content.ReadFromJsonAsync<TaskBody>())!;
        var done = (await (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/tasks", new { title = "Eski görev", allDay = false })).Content.ReadFromJsonAsync<TaskBody>())!;
        await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/tasks/{done.Id}/complete", new { });
        var foreign = (await (await other.PostIdempotentAsync($"/api/v1/families/{otherFamily}/tasks", new { title = "Başka ailenin görevi", allDay = false }))
            .Content.ReadFromJsonAsync<TaskBody>())!;

        string? listed = null, toolAnswer = null;
        api.Chat.Respond = messages =>
        {
            var tools = messages.Where(m => m.Role == "tool").ToList();
            if (tools.Count == 0)
            {
                return new ChatCompletion(null, [new ChatToolCall("c1", "list_tasks", """{"state":"open"}""")], 100, 10);
            }

            if (tools.Count == 1)
            {
                listed = tools[0].Content;
                var ids = string.Join(",", new[] { bag.Id, done.Id, foreign.Id, Guid.NewGuid() }.Select(id => $"\"{id}\""));
                return new ChatCompletion(null, [new ChatToolCall("c2", "complete_task", $$"""{"taskIds":[{{ids}}]}""")], 100, 10);
            }

            toolAnswer = tools[1].Content;
            return new ChatCompletion("Harika! Tamamlandı olarak işaretleyeyim mi?", [], 150, 20);
        };
        try
        {
            var reply = (await (await Say(owner, familyId, "Yüzme çantasını hazırladım")).Content.ReadFromJsonAsync<AssistantReplyBody>())!;

            listed.Should().Contain(bag.Id.ToString());
            toolAnswer.Should().Contain("waitingForConfirmation");
            reply.TaskSuggestions!.Select(t => t.Id).Should().Equal(bag.Id);
            reply.Proposals.Should().BeEmpty();

            // Nothing was completed: the parent confirms through the tasks endpoint.
            (await owner.GetFromJsonAsync<TaskBody>($"/api/v1/families/{familyId}/tasks/{bag.Id}"))!.State.Should().Be("Open");
            (await other.GetFromJsonAsync<TaskBody>($"/api/v1/families/{otherFamily}/tasks/{foreign.Id}"))!.State.Should().Be("Open");
            (await owner.PostIdempotentAsync($"/api/v1/families/{familyId}/tasks/{bag.Id}/complete", new { })).StatusCode.Should().Be(HttpStatusCode.OK);
        }
        finally
        {
            api.Chat.Respond = _ => throw new AiUnavailableException("reset");
        }
    }

    [Fact]
    public async Task Complete_task_with_only_foreign_ids_suggests_nothing()
    {
        var (owner, familyId) = await Family();
        var (other, otherFamily) = await Family();
        var foreign = (await (await other.PostIdempotentAsync($"/api/v1/families/{otherFamily}/tasks", new { title = "Gizli", allDay = false })).Content.ReadFromJsonAsync<TaskBody>())!;

        string? toolAnswer = null;
        api.Chat.Respond = messages =>
        {
            var tool = messages.LastOrDefault(m => m.Role == "tool");
            if (tool is null)
            {
                return new ChatCompletion(null, [new ChatToolCall("c1", "complete_task", $$"""{"taskIds":["{{foreign.Id}}"]}""")], 100, 10);
            }

            toolAnswer = tool.Content;
            return new ChatCompletion("Böyle bir görev bulamadım.", [], 150, 20);
        };
        try
        {
            var reply = (await (await Say(owner, familyId, "Gizli işi bitirdim")).Content.ReadFromJsonAsync<AssistantReplyBody>())!;

            reply.TaskSuggestions.Should().BeEmpty();
            toolAnswer.Should().Contain("no such open task").And.NotContain("Gizli");
        }
        finally
        {
            api.Chat.Respond = _ => throw new AiUnavailableException("reset");
        }
    }

    [Theory]
    [InlineData("Yüzme çantasını hazırladım")]
    [InlineData("I packed the swim bag")]
    public async Task Without_ai_done_statements_point_to_the_task_list(string text)
    {
        var (owner, familyId) = await Family();

        var reply = (await (await Say(owner, familyId, text)).Content.ReadFromJsonAsync<AssistantReplyBody>())!;

        reply.Reply.Fallback.Should().BeTrue();
        reply.TaskSuggestions.Should().BeEmpty();
        reply.Reply.Content.Should().NotContain("planlanmış bir şey yok").And.NotContain("Nothing planned");
    }
}
