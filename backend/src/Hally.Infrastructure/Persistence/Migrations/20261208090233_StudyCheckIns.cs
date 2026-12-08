using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class StudyCheckIns : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<bool>(
                name: "auto_stopped",
                table: "study_sessions",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<int>(
                name: "check_in_minutes",
                table: "study_sessions",
                type: "integer",
                nullable: true);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "last_confirmed_at",
                table: "study_sessions",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "next_check_in_at",
                table: "study_sessions",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "unanswered_check_ins",
                table: "study_sessions",
                type: "integer",
                nullable: false,
                defaultValue: 0);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "auto_stopped",
                table: "study_sessions");

            migrationBuilder.DropColumn(
                name: "check_in_minutes",
                table: "study_sessions");

            migrationBuilder.DropColumn(
                name: "last_confirmed_at",
                table: "study_sessions");

            migrationBuilder.DropColumn(
                name: "next_check_in_at",
                table: "study_sessions");

            migrationBuilder.DropColumn(
                name: "unanswered_check_ins",
                table: "study_sessions");
        }
    }
}
