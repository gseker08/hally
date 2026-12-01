using System.Security.Cryptography;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Unicode;
using Hally.Api.Common;
using Hally.Api.Features.Sharing;
using Hally.Domain.Common;
using Hally.Domain.Families;
using Hally.Domain.Users;
using Hally.Infrastructure.Persistence;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;

namespace Hally.Api.Features.Invitations;

/// <summary>What an invite link (https://{api}/i/{token}) shows in a browser: who invites, an "open in Hally" button,
/// the store links and the code to paste in the app. Before this the link answered with a JSON 404.</summary>
[ApiController]
[AllowAnonymous]
[ApiExplorerSettings(IgnoreApi = true)]
[Route("i/{token}")]
public class InvitePageController(HallyDbContext db, IOptions<AppOptions> app, TimeProvider clock) : ControllerBase
{
    private static readonly HtmlEncoder Html = HtmlEncoder.Create(UnicodeRanges.All);

    // Copies the code; allowed by its hash in the page's Content-Security-Policy.
    private const string CopyScript =
        "document.getElementById('copy').addEventListener('click',function(){var c=document.getElementById('code').textContent;" +
        "navigator.clipboard&&navigator.clipboard.writeText(c).then(function(){var b=document.getElementById('copy');b.textContent=b.dataset.done;});});";

    [HttpGet]
    public async Task<IActionResult> Show(string token, CancellationToken ct)
    {
        var lang = Locales.Normalize(Request.Headers.AcceptLanguage.ToString());
        string T(string key, params (string, object?)[] args) => Texts.Get(lang, key, args);
        var options = app.Value;

        var invitation = await db.Invitations.AsNoTracking().Include(i => i.Family)
            .FirstOrDefaultAsync(i => i.TokenHash == Crypto.Sha256(token), ct);
        var now = clock.GetUtcNow();
        if (invitation is null || invitation.StatusAt(now) != InvitationStatus.Pending)
        {
            var gone = $"<h1>{Html.Encode(T("invitePage.gone.heading"))}</h1><p class=\"empty\">{Html.Encode(T("invitePage.gone.body"))}</p>";
            return Page(SharedPage.Layout(options.Name, Html.Encode(T("invitePage.title")), gone, lang), invitation is null ? 404 : 410);
        }

        var inviter = await db.Users.AsNoTracking().Where(u => u.Id == invitation.InvitedByUserId).Select(u => u.DisplayName).FirstAsync(ct);
        var role = invitation.Kinship is not null ? "relative" : invitation.Role == FamilyRole.Caregiver ? "caregiver" : "parent";
        var tz = invitation.Family!.TimeZoneId;
        var expires = FamilyTimeZone.ToFamilyTime(invitation.ExpiresAt, tz).ToString(T("format.expires"), Texts.Culture(lang));

        var sb = new StringBuilder();
        sb.Append($"<h1>{Html.Encode(T("invitePage.heading", ("name", inviter.Split(' ')[0]), ("family", invitation.Family.Name), ("app", options.Name)))}</h1>");
        sb.Append($"<p class=\"role\">{Html.Encode(T($"invitePage.role.{role}"))}</p>");
        // Opens the app when it is installed (custom scheme; Flutter routes the path /i/{token}).
        sb.Append($"<a class=\"btn\" href=\"{Html.Encode($"hally://open/i/{Uri.EscapeDataString(token)}")}\">{Html.Encode(T("invitePage.open", ("app", options.Name)))}</a>");
        sb.Append($"<h2>{Html.Encode(T("invitePage.noApp"))}</h2><ol>");
        var stores = new List<string>();
        if (!string.IsNullOrWhiteSpace(options.PlayStoreUrl))
        {
            stores.Add($"<a class=\"store\" href=\"{Html.Encode(options.PlayStoreUrl)}\">Google Play</a>");
        }

        if (!string.IsNullOrWhiteSpace(options.AppStoreUrl))
        {
            stores.Add($"<a class=\"store\" href=\"{Html.Encode(options.AppStoreUrl)}\">App Store</a>");
        }

        sb.Append($"<li>{Html.Encode(T("invitePage.step.install", ("app", options.Name)))}{(stores.Count > 0 ? $"<span class=\"stores\">{string.Join("", stores)}</span>" : "")}</li>");
        sb.Append($"<li>{Html.Encode(T("invitePage.step.join", ("app", options.Name)))}</li>");
        sb.Append($"<li>{Html.Encode(T("invitePage.step.paste"))}</li></ol>");
        sb.Append($"<div class=\"code\"><span id=\"code\">{Html.Encode(token)}</span>");
        sb.Append($"<button id=\"copy\" type=\"button\" data-done=\"{Html.Encode(T("invitePage.copied"))}\">{Html.Encode(T("invitePage.copy"))}</button></div>");
        sb.Append($"<p class=\"foot\">{Html.Encode(T("invitePage.expires", ("date", expires)))}</p>");

        const string css = ".role{color:var(--muted);margin:-8px 0 18px}" +
                           ".btn{display:block;text-align:center;text-decoration:none;font-weight:700;border-radius:999px;padding:14px 16px;background:var(--brand);color:var(--onbrand)}" +
                           "ol{padding-left:20px;margin:0}ol li{background:none;border:0;padding:4px 0;display:list-item}" +
                           ".stores{display:flex;gap:8px;margin-top:8px}.store{flex:1;text-align:center;border:1px solid var(--line);background:var(--card);border-radius:12px;padding:10px;color:var(--ink);text-decoration:none;font-weight:600}" +
                           ".code{display:flex;align-items:center;gap:10px;background:var(--card);border:1px solid var(--line);border-radius:16px;padding:12px 14px;margin-top:14px}" +
                           "#code{flex:1;font-family:ui-monospace,Menlo,monospace;font-size:15px;word-break:break-all}.code button{width:auto}";
        var html = SharedPage.Layout(options.Name, Html.Encode(T("invitePage.title")), sb.ToString(), lang, css, $"<script>{CopyScript}</script>");
        return Page(html, 200);
    }

    private ContentResult Page(string html, int status)
    {
        Response.Headers.CacheControl = "no-store";
        Response.Headers["Referrer-Policy"] = "no-referrer";
        Response.Headers["X-Robots-Tag"] = "noindex, nofollow";
        Response.Headers["X-Content-Type-Options"] = "nosniff";
        Response.Headers.ContentSecurityPolicy =
            $"default-src 'none'; style-src 'unsafe-inline'; script-src 'sha256-{ScriptHash}'; frame-ancestors 'none'";
        return new ContentResult { Content = html, ContentType = "text/html; charset=utf-8", StatusCode = status };
    }

    private static readonly string ScriptHash = Convert.ToBase64String(SHA256.HashData(Encoding.UTF8.GetBytes(CopyScript)));
}
