using System;
using System.Collections.Generic;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class CaregiverDeparture : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<bool>(
                name: "ask_handoff",
                table: "family_members",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<bool>(
                name: "ask_note",
                table: "family_members",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<bool>(
                name: "departing",
                table: "family_members",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.CreateTable(
                name: "caregiver_handovers",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    caregiver_user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    kind = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    item_id = table.Column<Guid>(type: "uuid", nullable: false),
                    to_user_id = table.Column<Guid>(type: "uuid", nullable: true),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_caregiver_handovers", x => x.id);
                    table.ForeignKey(
                        name: "fk_caregiver_handovers_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_caregiver_handovers_users_caregiver_user_id",
                        column: x => x.caregiver_user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_caregiver_handovers_users_to_user_id",
                        column: x => x.to_user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.SetNull);
                });

            migrationBuilder.CreateTable(
                name: "caregiver_notes",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    child_id = table.Column<Guid>(type: "uuid", nullable: false),
                    by_user_id = table.Column<Guid>(type: "uuid", nullable: true),
                    by_name = table.Column<string>(type: "character varying(80)", maxLength: 80, nullable: true),
                    routines = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    watch = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    tips = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    updated_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_caregiver_notes", x => x.id);
                    table.ForeignKey(
                        name: "fk_caregiver_notes_children_child_id",
                        column: x => x.child_id,
                        principalTable: "children",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_caregiver_notes_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_caregiver_notes_users_by_user_id",
                        column: x => x.by_user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.SetNull);
                });

            migrationBuilder.CreateTable(
                name: "former_caregivers",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    display_name = table.Column<string>(type: "character varying(80)", maxLength: 80, nullable: false),
                    joined_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    left_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    child_ids = table.Column<List<Guid>>(type: "uuid[]", nullable: false, defaultValueSql: "'{}'::uuid[]"),
                    can_see_health = table.Column<bool>(type: "boolean", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_former_caregivers", x => x.id);
                    table.ForeignKey(
                        name: "fk_former_caregivers_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_former_caregivers_users_user_id",
                        column: x => x.user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "ix_caregiver_handovers_caregiver_user_id",
                table: "caregiver_handovers",
                column: "caregiver_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_caregiver_handovers_family_id_caregiver_user_id_kind_item_id",
                table: "caregiver_handovers",
                columns: new[] { "family_id", "caregiver_user_id", "kind", "item_id" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "ix_caregiver_handovers_to_user_id",
                table: "caregiver_handovers",
                column: "to_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_caregiver_notes_by_user_id",
                table: "caregiver_notes",
                column: "by_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_caregiver_notes_child_id_by_user_id",
                table: "caregiver_notes",
                columns: new[] { "child_id", "by_user_id" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "ix_caregiver_notes_family_id",
                table: "caregiver_notes",
                column: "family_id");

            migrationBuilder.CreateIndex(
                name: "ix_former_caregivers_family_id_user_id",
                table: "former_caregivers",
                columns: new[] { "family_id", "user_id" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "ix_former_caregivers_user_id",
                table: "former_caregivers",
                column: "user_id");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "caregiver_handovers");

            migrationBuilder.DropTable(
                name: "caregiver_notes");

            migrationBuilder.DropTable(
                name: "former_caregivers");

            migrationBuilder.DropColumn(
                name: "ask_handoff",
                table: "family_members");

            migrationBuilder.DropColumn(
                name: "ask_note",
                table: "family_members");

            migrationBuilder.DropColumn(
                name: "departing",
                table: "family_members");
        }
    }
}
