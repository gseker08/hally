using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class OfferGuards : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropForeignKey(
                name: "fk_referrals_families_referred_family_id",
                table: "referrals");

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "transcribed_at",
                table: "family_messages",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.CreateTable(
                name: "used_offers",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    identity_hash = table.Column<string>(type: "character varying(64)", maxLength: 64, nullable: false),
                    kind = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_used_offers", x => x.id);
                });

            migrationBuilder.CreateIndex(
                name: "ix_used_offers_kind_identity_hash",
                table: "used_offers",
                columns: new[] { "kind", "identity_hash" },
                unique: true);

            // Sign-ins that already used the trial or an invite code keep that, also after deleting the account (same hash as UsedOffer.Hash).
            migrationBuilder.Sql("""
                INSERT INTO used_offers (id, identity_hash, kind, created_at)
                SELECT gen_random_uuid(), h, k, now() FROM (
                    SELECT DISTINCT encode(sha256(convert_to('hally-offer:' || lower(l.provider) || ':' || l.subject, 'UTF8')), 'hex') AS h, 'Trial' AS k
                    FROM subscriptions s JOIN external_logins l ON l.user_id = s.trial_started_by_user_id
                    UNION
                    SELECT DISTINCT encode(sha256(convert_to('hally-offer:' || lower(l.provider) || ':' || l.subject, 'UTF8')), 'hex'), 'Referral'
                    FROM referrals r JOIN external_logins l ON l.user_id = r.by_user_id
                ) x
                ON CONFLICT DO NOTHING;
                """);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "used_offers");

            migrationBuilder.DropColumn(
                name: "transcribed_at",
                table: "family_messages");

            migrationBuilder.AddForeignKey(
                name: "fk_referrals_families_referred_family_id",
                table: "referrals",
                column: "referred_family_id",
                principalTable: "families",
                principalColumn: "id",
                onDelete: ReferentialAction.Cascade);
        }
    }
}
