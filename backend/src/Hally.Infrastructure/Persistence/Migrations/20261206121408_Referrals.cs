using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class Referrals : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "gift_until",
                table: "subscriptions",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "referral_code",
                table: "families",
                type: "character varying(12)",
                maxLength: 12,
                nullable: true);

            migrationBuilder.CreateTable(
                name: "referrals",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    referrer_family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    referred_family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    by_user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    referrer_rewarded = table.Column<bool>(type: "boolean", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_referrals", x => x.id);
                    table.ForeignKey(
                        name: "fk_referrals_families_referred_family_id",
                        column: x => x.referred_family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "ix_families_referral_code",
                table: "families",
                column: "referral_code",
                unique: true,
                filter: "referral_code IS NOT NULL");

            migrationBuilder.CreateIndex(
                name: "ix_referrals_by_user_id",
                table: "referrals",
                column: "by_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_referrals_referred_family_id",
                table: "referrals",
                column: "referred_family_id",
                unique: true);

            migrationBuilder.CreateIndex(
                name: "ix_referrals_referrer_family_id_created_at",
                table: "referrals",
                columns: new[] { "referrer_family_id", "created_at" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "referrals");

            migrationBuilder.DropIndex(
                name: "ix_families_referral_code",
                table: "families");

            migrationBuilder.DropColumn(
                name: "gift_until",
                table: "subscriptions");

            migrationBuilder.DropColumn(
                name: "referral_code",
                table: "families");
        }
    }
}
