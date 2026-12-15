using System;
using System.Collections.Generic;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class PregnancyBabies : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<int>(
                name: "baby",
                table: "pregnancy_kicks",
                type: "integer",
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "baby_count",
                table: "pregnancies",
                type: "integer",
                nullable: false,
                defaultValue: 1);

            migrationBuilder.AddColumn<List<Guid>>(
                name: "born_child_ids",
                table: "pregnancies",
                type: "uuid[]",
                nullable: false,
                defaultValueSql: "'{}'::uuid[]");

            migrationBuilder.AddColumn<List<string>>(
                name: "nicknames",
                table: "pregnancies",
                type: "text[]",
                nullable: false,
                defaultValueSql: "'{}'::text[]");

            // Existing records are single babies: their nickname becomes the first (only) one.
            migrationBuilder.Sql("UPDATE pregnancies SET nicknames = ARRAY[COALESCE(nickname, '')], " +
                "born_child_ids = CASE WHEN born_child_id IS NULL THEN '{}'::uuid[] ELSE ARRAY[born_child_id] END;");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "baby",
                table: "pregnancy_kicks");

            migrationBuilder.DropColumn(
                name: "baby_count",
                table: "pregnancies");

            migrationBuilder.DropColumn(
                name: "born_child_ids",
                table: "pregnancies");

            migrationBuilder.DropColumn(
                name: "nicknames",
                table: "pregnancies");
        }
    }
}
