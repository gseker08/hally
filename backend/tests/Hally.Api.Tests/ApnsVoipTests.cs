using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using FluentAssertions;
using Hally.Api.Features.Notifications;

namespace Hally.Api.Tests;

public class ApnsVoipTests
{
    private static byte[] FromBase64Url(string s)
    {
        var b = s.Replace('-', '+').Replace('_', '/');
        return Convert.FromBase64String(b.PadRight(b.Length + ((4 - (b.Length % 4)) % 4), '='));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void The_provider_token_is_an_es256_jwt_apple_can_verify(bool base64)
    {
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var pem = key.ExportPkcs8PrivateKeyPem();
        var setting = base64 ? Convert.ToBase64String(Encoding.UTF8.GetBytes(pem)) : pem;
        var now = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);

        var jwt = ApnsVoipPushSender.CreateJwt(" KEY123 ", "TEAM456", setting, now);

        var parts = jwt.Split('.');
        parts.Should().HaveCount(3);
        using var header = JsonDocument.Parse(FromBase64Url(parts[0]));
        header.RootElement.GetProperty("alg").GetString().Should().Be("ES256");
        header.RootElement.GetProperty("kid").GetString().Should().Be("KEY123");
        using var claims = JsonDocument.Parse(FromBase64Url(parts[1]));
        claims.RootElement.GetProperty("iss").GetString().Should().Be("TEAM456");
        claims.RootElement.GetProperty("iat").GetInt64().Should().Be(1_800_000_000);
        key.VerifyData(Encoding.ASCII.GetBytes($"{parts[0]}.{parts[1]}"), FromBase64Url(parts[2]), HashAlgorithmName.SHA256).Should().BeTrue();
    }

    [Fact]
    public void The_voip_payload_has_what_callkit_shows()
    {
        var call = new VoipCall(Guid.NewGuid(), Guid.NewGuid(), "Murat · Yılmaz", "Murat", true, "Family", "u:abc");
        var payload = ApnsVoipPushSender.Payload(call);
        payload["kind"].Should().Be("CallIncoming");
        payload["callId"].Should().Be(call.CallId.ToString());
        payload["familyId"].Should().Be(call.FamilyId.ToString());
        payload["title"].Should().Be("Murat · Yılmaz");
        payload["video"].Should().Be("1");
        payload.Should().ContainKey("aps");
    }
}
