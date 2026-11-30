using System;
using System.Collections.Generic;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class PrepLists : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "prep_templates",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    title = table.Column<string>(type: "character varying(60)", maxLength: 60, nullable: false),
                    emoji = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    items = table.Column<List<string>>(type: "text[]", nullable: false, defaultValueSql: "'{}'::text[]"),
                    keyword = table.Column<string>(type: "character varying(40)", maxLength: 40, nullable: true),
                    event_ids = table.Column<List<Guid>>(type: "uuid[]", nullable: false, defaultValueSql: "'{}'::uuid[]"),
                    reminder_time = table.Column<TimeOnly>(type: "time without time zone", nullable: true),
                    child_phone = table.Column<bool>(type: "boolean", nullable: false),
                    archived = table.Column<bool>(type: "boolean", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_prep_templates", x => x.id);
                    table.ForeignKey(
                        name: "fk_prep_templates_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "prep_lists",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    template_id = table.Column<Guid>(type: "uuid", nullable: true),
                    title = table.Column<string>(type: "character varying(60)", maxLength: 60, nullable: false),
                    emoji = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    day = table.Column<DateOnly>(type: "date", nullable: false),
                    event_id = table.Column<Guid>(type: "uuid", nullable: true),
                    child_ids = table.Column<List<Guid>>(type: "uuid[]", nullable: false, defaultValueSql: "'{}'::uuid[]"),
                    reminder_time = table.Column<TimeOnly>(type: "time without time zone", nullable: true),
                    child_phone = table.Column<bool>(type: "boolean", nullable: false),
                    dismissed = table.Column<bool>(type: "boolean", nullable: false),
                    completed_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_prep_lists", x => x.id);
                    table.ForeignKey(
                        name: "fk_prep_lists_events_event_id",
                        column: x => x.event_id,
                        principalTable: "events",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_prep_lists_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_prep_lists_prep_templates_template_id",
                        column: x => x.template_id,
                        principalTable: "prep_templates",
                        principalColumn: "id",
                        onDelete: ReferentialAction.SetNull);
                });

            migrationBuilder.CreateTable(
                name: "prep_items",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    list_id = table.Column<Guid>(type: "uuid", nullable: false),
                    position = table.Column<int>(type: "integer", nullable: false),
                    text = table.Column<string>(type: "character varying(80)", maxLength: 80, nullable: false),
                    done = table.Column<bool>(type: "boolean", nullable: false),
                    done_by_user_id = table.Column<Guid>(type: "uuid", nullable: true),
                    done_by_child_id = table.Column<Guid>(type: "uuid", nullable: true),
                    done_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_prep_items", x => x.id);
                    table.ForeignKey(
                        name: "fk_prep_items_children_done_by_child_id",
                        column: x => x.done_by_child_id,
                        principalTable: "children",
                        principalColumn: "id",
                        onDelete: ReferentialAction.SetNull);
                    table.ForeignKey(
                        name: "fk_prep_items_prep_lists_list_id",
                        column: x => x.list_id,
                        principalTable: "prep_lists",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_prep_items_users_done_by_user_id",
                        column: x => x.done_by_user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.SetNull);
                });

            migrationBuilder.CreateIndex(
                name: "ix_prep_items_done_by_child_id",
                table: "prep_items",
                column: "done_by_child_id");

            migrationBuilder.CreateIndex(
                name: "ix_prep_items_done_by_user_id",
                table: "prep_items",
                column: "done_by_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_prep_items_list_id",
                table: "prep_items",
                column: "list_id");

            migrationBuilder.CreateIndex(
                name: "ix_prep_lists_event_id",
                table: "prep_lists",
                column: "event_id");

            migrationBuilder.CreateIndex(
                name: "ix_prep_lists_family_id_day",
                table: "prep_lists",
                columns: new[] { "family_id", "day" });

            migrationBuilder.CreateIndex(
                name: "ix_prep_lists_template_id_event_id_day",
                table: "prep_lists",
                columns: new[] { "template_id", "event_id", "day" },
                unique: true,
                filter: "event_id IS NOT NULL");

            migrationBuilder.CreateIndex(
                name: "ix_prep_templates_family_id",
                table: "prep_templates",
                column: "family_id");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "prep_items");

            migrationBuilder.DropTable(
                name: "prep_lists");

            migrationBuilder.DropTable(
                name: "prep_templates");
        }
    }
}
