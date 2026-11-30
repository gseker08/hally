using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class FamilyAndMemberPhotos : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "photo_content_type",
                table: "family_members",
                type: "character varying(40)",
                maxLength: 40,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "photo_key",
                table: "family_members",
                type: "character varying(120)",
                maxLength: 120,
                nullable: true);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "photo_updated_at",
                table: "family_members",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "photo_content_type",
                table: "families",
                type: "character varying(40)",
                maxLength: 40,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "photo_key",
                table: "families",
                type: "character varying(120)",
                maxLength: 120,
                nullable: true);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "photo_updated_at",
                table: "families",
                type: "timestamp with time zone",
                nullable: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "photo_content_type",
                table: "family_members");

            migrationBuilder.DropColumn(
                name: "photo_key",
                table: "family_members");

            migrationBuilder.DropColumn(
                name: "photo_updated_at",
                table: "family_members");

            migrationBuilder.DropColumn(
                name: "photo_content_type",
                table: "families");

            migrationBuilder.DropColumn(
                name: "photo_key",
                table: "families");

            migrationBuilder.DropColumn(
                name: "photo_updated_at",
                table: "families");
        }
    }
}
