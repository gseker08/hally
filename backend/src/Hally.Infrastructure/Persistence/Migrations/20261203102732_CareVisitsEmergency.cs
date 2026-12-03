using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class CareVisitsEmergency : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<Guid>(
                name: "child_id",
                table: "share_links",
                type: "uuid",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "after_note",
                table: "health_appointments",
                type: "character varying(1000)",
                maxLength: 1000,
                nullable: true);

            migrationBuilder.CreateTable(
                name: "appointment_questions",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    appointment_id = table.Column<Guid>(type: "uuid", nullable: false),
                    created_by_user_id = table.Column<Guid>(type: "uuid", nullable: true),
                    text = table.Column<string>(type: "character varying(200)", maxLength: 200, nullable: false),
                    done = table.Column<bool>(type: "boolean", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_appointment_questions", x => x.id);
                    table.ForeignKey(
                        name: "fk_appointment_questions_health_appointments_appointment_id",
                        column: x => x.appointment_id,
                        principalTable: "health_appointments",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_appointment_questions_users_created_by_user_id",
                        column: x => x.created_by_user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.SetNull);
                });

            migrationBuilder.CreateTable(
                name: "care_visit_logs",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    child_id = table.Column<Guid>(type: "uuid", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    kind = table.Column<string>(type: "character varying(10)", maxLength: 10, nullable: false),
                    note = table.Column<string>(type: "character varying(200)", maxLength: 200, nullable: true),
                    at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_care_visit_logs", x => x.id);
                    table.ForeignKey(
                        name: "fk_care_visit_logs_children_child_id",
                        column: x => x.child_id,
                        principalTable: "children",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_care_visit_logs_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_care_visit_logs_users_user_id",
                        column: x => x.user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "care_visit_plans",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    child_id = table.Column<Guid>(type: "uuid", nullable: false),
                    day = table.Column<int>(type: "integer", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    kind = table.Column<string>(type: "character varying(10)", maxLength: 10, nullable: false),
                    note = table.Column<string>(type: "character varying(80)", maxLength: 80, nullable: true),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_care_visit_plans", x => x.id);
                    table.ForeignKey(
                        name: "fk_care_visit_plans_children_child_id",
                        column: x => x.child_id,
                        principalTable: "children",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_care_visit_plans_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_care_visit_plans_users_user_id",
                        column: x => x.user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "emergency_contacts",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    child_id = table.Column<Guid>(type: "uuid", nullable: false),
                    order = table.Column<int>(type: "integer", nullable: false),
                    name = table.Column<string>(type: "character varying(60)", maxLength: 60, nullable: false),
                    relation = table.Column<string>(type: "character varying(30)", maxLength: 30, nullable: true),
                    phone = table.Column<string>(type: "character varying(30)", maxLength: 30, nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_emergency_contacts", x => x.id);
                    table.ForeignKey(
                        name: "fk_emergency_contacts_children_child_id",
                        column: x => x.child_id,
                        principalTable: "children",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_emergency_contacts_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "ix_share_links_child_id",
                table: "share_links",
                column: "child_id");

            migrationBuilder.CreateIndex(
                name: "ix_appointment_questions_appointment_id",
                table: "appointment_questions",
                column: "appointment_id");

            migrationBuilder.CreateIndex(
                name: "ix_appointment_questions_created_by_user_id",
                table: "appointment_questions",
                column: "created_by_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_care_visit_logs_child_id_at",
                table: "care_visit_logs",
                columns: new[] { "child_id", "at" });

            migrationBuilder.CreateIndex(
                name: "ix_care_visit_logs_family_id",
                table: "care_visit_logs",
                column: "family_id");

            migrationBuilder.CreateIndex(
                name: "ix_care_visit_logs_user_id",
                table: "care_visit_logs",
                column: "user_id");

            migrationBuilder.CreateIndex(
                name: "ix_care_visit_plans_child_id",
                table: "care_visit_plans",
                column: "child_id");

            migrationBuilder.CreateIndex(
                name: "ix_care_visit_plans_family_id",
                table: "care_visit_plans",
                column: "family_id");

            migrationBuilder.CreateIndex(
                name: "ix_care_visit_plans_user_id",
                table: "care_visit_plans",
                column: "user_id");

            migrationBuilder.CreateIndex(
                name: "ix_emergency_contacts_child_id_order",
                table: "emergency_contacts",
                columns: new[] { "child_id", "order" });

            migrationBuilder.CreateIndex(
                name: "ix_emergency_contacts_family_id",
                table: "emergency_contacts",
                column: "family_id");

            migrationBuilder.AddForeignKey(
                name: "fk_share_links_children_child_id",
                table: "share_links",
                column: "child_id",
                principalTable: "children",
                principalColumn: "id",
                onDelete: ReferentialAction.Cascade);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropForeignKey(
                name: "fk_share_links_children_child_id",
                table: "share_links");

            migrationBuilder.DropTable(
                name: "appointment_questions");

            migrationBuilder.DropTable(
                name: "care_visit_logs");

            migrationBuilder.DropTable(
                name: "care_visit_plans");

            migrationBuilder.DropTable(
                name: "emergency_contacts");

            migrationBuilder.DropIndex(
                name: "ix_share_links_child_id",
                table: "share_links");

            migrationBuilder.DropColumn(
                name: "child_id",
                table: "share_links");

            migrationBuilder.DropColumn(
                name: "after_note",
                table: "health_appointments");
        }
    }
}
