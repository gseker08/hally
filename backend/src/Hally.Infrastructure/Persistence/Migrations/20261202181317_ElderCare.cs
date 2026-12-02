using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class ElderCare : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<bool>(
                name: "cares_for_children",
                table: "families",
                type: "boolean",
                nullable: false,
                defaultValue: true);

            migrationBuilder.AddColumn<bool>(
                name: "cares_for_elders",
                table: "families",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "consent_at",
                table: "children",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "kind",
                table: "children",
                type: "character varying(12)",
                maxLength: 12,
                nullable: false,
                defaultValue: "Child");

            migrationBuilder.AddColumn<string>(
                name: "relation",
                table: "children",
                type: "character varying(24)",
                maxLength: 24,
                nullable: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "cares_for_children",
                table: "families");

            migrationBuilder.DropColumn(
                name: "cares_for_elders",
                table: "families");

            migrationBuilder.DropColumn(
                name: "consent_at",
                table: "children");

            migrationBuilder.DropColumn(
                name: "kind",
                table: "children");

            migrationBuilder.DropColumn(
                name: "relation",
                table: "children");
        }
    }
}
