using System;
using System.Collections.Generic;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class Pregnancies : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "pregnancies",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    carrier_user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    nickname = table.Column<string>(type: "character varying(30)", maxLength: 30, nullable: true),
                    due_date = table.Column<DateOnly>(type: "date", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    consent_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    full_viewers = table.Column<List<Guid>>(type: "uuid[]", nullable: false),
                    countdown_viewers = table.Column<List<Guid>>(type: "uuid[]", nullable: false),
                    show_to_children = table.Column<bool>(type: "boolean", nullable: false),
                    born_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    born_child_id = table.Column<Guid>(type: "uuid", nullable: true)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_pregnancies", x => x.id);
                    table.ForeignKey(
                        name: "fk_pregnancies_children_born_child_id",
                        column: x => x.born_child_id,
                        principalTable: "children",
                        principalColumn: "id",
                        onDelete: ReferentialAction.SetNull);
                    table.ForeignKey(
                        name: "fk_pregnancies_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_pregnancies_users_carrier_user_id",
                        column: x => x.carrier_user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "ix_pregnancies_born_child_id",
                table: "pregnancies",
                column: "born_child_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancies_carrier_user_id",
                table: "pregnancies",
                column: "carrier_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancies_family_id_carrier_user_id",
                table: "pregnancies",
                columns: new[] { "family_id", "carrier_user_id" });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "pregnancies");
        }
    }
}
