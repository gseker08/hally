using System;
using System.Collections.Generic;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class PregnancyCheckups : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "pregnancy_checkups",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    pregnancy_id = table.Column<Guid>(type: "uuid", nullable: false),
                    kind = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    title = table.Column<string>(type: "character varying(80)", maxLength: 80, nullable: false),
                    at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    doctor = table.Column<string>(type: "character varying(80)", maxLength: 80, nullable: true),
                    place = table.Column<string>(type: "character varying(120)", maxLength: 120, nullable: true),
                    remind_minutes = table.Column<List<int>>(type: "integer[]", nullable: false),
                    driver_user_id = table.Column<Guid>(type: "uuid", nullable: true),
                    result = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    created_by_user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_pregnancy_checkups", x => x.id);
                    table.ForeignKey(
                        name: "fk_pregnancy_checkups_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_pregnancy_checkups_pregnancies_pregnancy_id",
                        column: x => x.pregnancy_id,
                        principalTable: "pregnancies",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_pregnancy_checkups_users_driver_user_id",
                        column: x => x.driver_user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.SetNull);
                });

            migrationBuilder.CreateTable(
                name: "pregnancy_checkup_questions",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    checkup_id = table.Column<Guid>(type: "uuid", nullable: false),
                    text = table.Column<string>(type: "character varying(200)", maxLength: 200, nullable: false),
                    done = table.Column<bool>(type: "boolean", nullable: false),
                    created_by_user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_pregnancy_checkup_questions", x => x.id);
                    table.ForeignKey(
                        name: "fk_pregnancy_checkup_questions_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_pregnancy_checkup_questions_pregnancy_checkups_checkup_id",
                        column: x => x.checkup_id,
                        principalTable: "pregnancy_checkups",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_checkup_questions_checkup_id",
                table: "pregnancy_checkup_questions",
                column: "checkup_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_checkup_questions_family_id",
                table: "pregnancy_checkup_questions",
                column: "family_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_checkups_driver_user_id",
                table: "pregnancy_checkups",
                column: "driver_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_checkups_family_id",
                table: "pregnancy_checkups",
                column: "family_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_checkups_pregnancy_id_at",
                table: "pregnancy_checkups",
                columns: new[] { "pregnancy_id", "at" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "pregnancy_checkup_questions");

            migrationBuilder.DropTable(
                name: "pregnancy_checkups");
        }
    }
}
