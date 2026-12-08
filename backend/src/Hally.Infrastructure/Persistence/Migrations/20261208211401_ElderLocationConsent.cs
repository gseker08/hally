using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class ElderLocationConsent : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<bool>(
                name: "consent",
                table: "location_shares",
                type: "boolean",
                nullable: true);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "consent_at",
                table: "location_shares",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<bool>(
                name: "needs_consent",
                table: "location_shares",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            // A relative the family already shared: from now on their own "Evet" on the Kolay mod phone is needed.
            migrationBuilder.Sql(
                "UPDATE location_shares s SET needs_consent = true, latitude = NULL, longitude = NULL, accuracy_meters = NULL, battery_percent = NULL, " +
                "position_at = NULL, place_id = NULL, place_since = NULL FROM children c WHERE s.kind = 'Child' AND s.subject_id = c.id AND c.kind = 'Elder';");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "consent",
                table: "location_shares");

            migrationBuilder.DropColumn(
                name: "consent_at",
                table: "location_shares");

            migrationBuilder.DropColumn(
                name: "needs_consent",
                table: "location_shares");
        }
    }
}
