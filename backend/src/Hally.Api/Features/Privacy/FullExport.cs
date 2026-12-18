using System.Data;
using System.Text.Json;
using Hally.Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata;

namespace Hally.Api.Features.Privacy;

/// <summary>
/// The "every table" part of the data export (KVKK md. 11, data portability): for a family where the caller is a
/// parent, every row of every table that belongs to that family or to one of its children; for every caller, every row
/// that names them. Built from the database model, so a new feature's table is included without anyone remembering to
/// add it. Columns that are secrets or storage internals (tokens, hashes, keys, PINs, encrypted blobs) are left out.
/// </summary>
public static class FullExport
{
    /// <summary>Internal bookkeeping with nothing personal to give back, or only secrets.</summary>
    private static readonly HashSet<string> SkippedTables =
    [
        "idempotency_records", "refresh_tokens", "used_offers", "analytics_events", "__EFMigrationsHistory",
    ];

    private static readonly string[] SecretParts = ["token", "hash", "secret", "password", "pin", "salt", "cipher", "encrypted", "private"];

    /// <summary>Family tables that also hold another adult's own things (their assistant chats, notifications,
    /// private chats, calendars, location). A parent gets the family's rows, but of these only their own and the
    /// children's.</summary>
    private const string MyThreads =
        "SELECT x.id FROM message_threads x WHERE x.family_id = @f AND (x.kind = 'Family' OR x.user_a = @u OR x.user_b = @u)";

    /// <summary>The caller's own pregnancies. Everything hanging off a pregnancy (kicks, check-ups and results,
    /// "Nasılsın?", prep and help lists) is the pregnant person's health data, so only they get it, like the
    /// pregnancy itself.</summary>
    private const string MyPregnancies = "SELECT y.id FROM pregnancies y WHERE y.family_id = @f AND y.carrier_user_id = @u";

    /// <summary>Relatives whose care costs are set to be shared between others, without the caller.</summary>
    private const string HiddenCosts = "SELECT y.person_id FROM care_cost_settings y WHERE y.family_id = @f AND NOT (@u = ANY(y.sharer_ids) OR @u = ANY(y.viewer_ids))";

    private const string MyPregnancy = "t.pregnancy_id IN (" + MyPregnancies + ")";

    private static readonly Dictionary<string, string> PersonalInFamily = new(StringComparer.Ordinal)
    {
        ["conversations"] = "t.user_id = @u",
        ["chat_messages"] = "t.conversation_id IN (SELECT y.id FROM conversations y WHERE y.user_id = @u)",
        ["notifications"] = "t.user_id = @u",
        ["calendar_feeds"] = "t.user_id = @u",
        ["external_events"] = "t.owner_user_id = @u",
        ["tip_dismissals"] = "t.user_id = @u",
        ["consent_records"] = "(t.user_id = @u OR t.child_id = ANY(@c))",
        ["reminders"] = "(t.recipient_user_id IS NULL OR t.recipient_user_id = @u OR t.created_by_user_id = @u)",
        ["message_threads"] = "(t.kind = 'Family' OR t.user_a = @u OR t.user_b = @u)",
        ["family_messages"] = "t.thread_id IN (" + MyThreads + ")",
        ["calls"] = "(t.caller_identity = @i OR t.callee_identity = @i OR @i = ANY(t.invited))",
        ["location_shares"] = "(t.subject_id = @u OR t.subject_id = ANY(@c))",
        ["place_visits"] = "(t.subject_id = @u OR t.subject_id = ANY(@c))",
        // Health data of the pregnant person: only theirs, never the partner's even when it is shared with them.
        ["pregnancies"] = "t.carrier_user_id = @u",
        ["pregnancy_kicks"] = MyPregnancy,
        ["pregnancy_memories"] = MyPregnancy,
        ["pregnancy_checkups"] = MyPregnancy,
        ["pregnancy_checkup_questions"] = "t.checkup_id IN (SELECT z.id FROM pregnancy_checkups z WHERE z.pregnancy_id IN (" + MyPregnancies + "))",
        ["pregnancy_prep_items"] = MyPregnancy,
        ["pregnancy_helps"] = MyPregnancy,
        ["pregnancy_feelings"] = MyPregnancy,
        // "İsim bulalım" swipes are private to each person, even from the pregnant person.
        ["pregnancy_name_votes"] = "t.user_id = @u",
        ["pregnancy_names_added"] = "t.added_by_user_id = @u",
        // A relative's care costs: only for who shares, paid or views them (same rule as CostAccess in the app).
        ["expenses"] = "(t.child_id IS NULL OR t.paid_by_user_id = @u OR @u = ANY(t.shared_with) OR t.child_id NOT IN (" + HiddenCosts + "))",
        ["settlements"] = "(t.person_id IS NULL OR t.from_user_id = @u OR t.to_user_id = @u OR t.person_id NOT IN (" + HiddenCosts + "))",
        ["care_cost_settings"] = "(@u = ANY(t.sharer_ids) OR @u = ANY(t.viewer_ids))",
    };

    /// <summary>Family tables that reach the family only through a parent row.</summary>
    private static readonly Dictionary<string, string> ThroughParent = new(StringComparer.Ordinal)
    {
        ["appointment_questions"] = "t.appointment_id IN (SELECT y.id FROM health_appointments y WHERE y.family_id = @f)",
        ["prep_items"] = "t.list_id IN (SELECT y.id FROM prep_lists y WHERE y.family_id = @f)",
        ["vault_files"] = "t.document_id IN (SELECT y.id FROM vault_documents y WHERE y.family_id = @f)",
        ["referrals"] = "(t.referrer_family_id = @f OR t.referred_family_id = @f)",
    };

    public static bool IsSecret(string column) =>
        SecretParts.Any(p => column.Contains(p, StringComparison.OrdinalIgnoreCase)) ||
        column.EndsWith("_key", StringComparison.OrdinalIgnoreCase) || column.Equals("key", StringComparison.OrdinalIgnoreCase);

    private sealed record Table(string Name, IReadOnlyList<string> Columns, bool HasFamily, bool HasChild, IReadOnlyList<string> UserColumns);

    private static List<Table> Tables(HallyDbContext db)
    {
        var tables = new Dictionary<string, Table>();
        foreach (var entity in db.Model.GetEntityTypes())
        {
            var name = entity.GetTableName();
            if (name is null || entity.IsOwned() || SkippedTables.Contains(name) || tables.ContainsKey(name))
            {
                continue;
            }

            var store = StoreObjectIdentifier.Table(name, entity.GetSchema());
            var columns = entity.GetProperties().Select(p => p.GetColumnName(store)).OfType<string>().Distinct().ToList();
            var userColumns = columns.Where(c => c == "user_id" || (c.EndsWith("_user_id", StringComparison.Ordinal) && c != "user_id")).ToList();
            tables[name] = new Table(name, columns, columns.Contains("family_id"), columns.Contains("child_id"), userColumns);
        }

        return tables.Values.OrderBy(t => t.Name, StringComparer.Ordinal).ToList();
    }

    /// <summary>Rows per table, secrets removed. <paramref name="where"/> uses @f (family), @c (children), @u (user).</summary>
    private static async Task<Dictionary<string, List<JsonElement>>> QueryAsync(HallyDbContext db, IEnumerable<(Table Table, string Where)> parts,
        Guid? familyId, Guid[] childIds, Guid userId, CancellationToken ct, Guid[]? coveredFamilies = null)
    {
        var result = new Dictionary<string, List<JsonElement>>(StringComparer.Ordinal);
        var connection = db.Database.GetDbConnection();
        if (connection.State != ConnectionState.Open)
        {
            await connection.OpenAsync(ct);
        }

        foreach (var (table, where) in parts)
        {
            var secrets = table.Columns.Where(IsSecret).ToList();
            var json = secrets.Count == 0 ? "to_jsonb(t)" : "to_jsonb(t) - " + string.Join(" - ", secrets.Select(s => $"'{s}'"));
            await using var command = connection.CreateCommand();
            // Table and column names come from the model, never from the request.
            command.CommandText = $"SELECT ({json})::text FROM \"{table.Name}\" t WHERE {where} LIMIT 50000";
            Add(command, "f", familyId ?? Guid.Empty);
            Add(command, "u", userId);
            var i = command.CreateParameter();
            i.ParameterName = "i";
            i.Value = $"u:{userId:N}";
            command.Parameters.Add(i);
            var c = command.CreateParameter();
            c.ParameterName = "c";
            c.Value = childIds;
            command.Parameters.Add(c);
            var covered = command.CreateParameter();
            covered.ParameterName = "p";
            covered.Value = coveredFamilies ?? [];
            command.Parameters.Add(covered);

            var rows = new List<JsonElement>();
            await using var reader = await command.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct))
            {
                using var doc = JsonDocument.Parse(reader.GetString(0));
                rows.Add(doc.RootElement.Clone());
            }

            if (rows.Count > 0)
            {
                result[table.Name] = rows;
            }
        }

        return result;
    }

    private static void Add(System.Data.Common.DbCommand command, string name, Guid value)
    {
        var p = command.CreateParameter();
        p.ParameterName = name;
        p.Value = value;
        command.Parameters.Add(p);
    }

    /// <summary>Everything stored for one family and its children (for a parent of that family).</summary>
    public static async Task<Dictionary<string, List<JsonElement>>> FamilyAsync(HallyDbContext db, Guid familyId, Guid userId, CancellationToken ct)
    {
        var children = await db.Children.AsNoTracking().Where(c => c.FamilyId == familyId).Select(c => c.Id).ToArrayAsync(ct);
        var parts = new List<(Table, string)>();
        foreach (var t in Tables(db))
        {
            if (t.Name == "families")
            {
                parts.Add((t, "t.id = @f"));
            }
            else if (t.HasFamily)
            {
                parts.Add((t, PersonalInFamily.TryGetValue(t.Name, out var mine) ? $"t.family_id = @f AND {mine}" : "t.family_id = @f"));
            }
            else if (ThroughParent.TryGetValue(t.Name, out var through))
            {
                parts.Add((t, through));
            }
            else if (t.HasChild)
            {
                parts.Add((t, "t.child_id = ANY(@c)"));
            }
        }

        return await QueryAsync(db, parts, familyId, children, userId, ct);
    }

    /// <summary>Every row that names the caller (their account, sign-ins, devices, consents, and in families where
    /// they are not a parent, what they added or did). Families in <paramref name="parentOf"/> are left out here
    /// because <see cref="FamilyAsync"/> already gives them whole.</summary>
    public static async Task<Dictionary<string, List<JsonElement>>> PersonalAsync(HallyDbContext db, Guid userId, Guid[] parentOf, CancellationToken ct)
    {
        var parts = new List<(Table, string)>();
        foreach (var t in Tables(db))
        {
            if (t.Name == "users")
            {
                parts.Add((t, "t.id = @u"));
            }
            else if (t.UserColumns.Count > 0)
            {
                var mine = "(" + string.Join(" OR ", t.UserColumns.Select(c => $"t.\"{c}\" = @u")) + ")";
                parts.Add((t, t.HasFamily ? $"{mine} AND NOT t.family_id = ANY(@p)" : mine));
            }
        }

        return await QueryAsync(db, parts, null, [], userId, ct, parentOf);
    }
}
