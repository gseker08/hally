using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class MedicationPlan : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "schedule_times",
                table: "medications",
                type: "character varying(60)",
                maxLength: 60,
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "stock",
                table: "medications",
                type: "integer",
                nullable: true);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "stock_updated_at",
                table: "medications",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "units_per_dose",
                table: "medications",
                type: "integer",
                nullable: false,
                defaultValue: 1);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "scheduled_for",
                table: "medication_doses",
                type: "timestamp with time zone",
                nullable: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "schedule_times",
                table: "medications");

            migrationBuilder.DropColumn(
                name: "stock",
                table: "medications");

            migrationBuilder.DropColumn(
                name: "stock_updated_at",
                table: "medications");

            migrationBuilder.DropColumn(
                name: "units_per_dose",
                table: "medications");

            migrationBuilder.DropColumn(
                name: "scheduled_for",
                table: "medication_doses");
        }
    }
}
