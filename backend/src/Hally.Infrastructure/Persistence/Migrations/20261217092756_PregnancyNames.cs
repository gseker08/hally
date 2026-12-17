using System;
using System.Collections.Generic;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class PregnancyNames : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<List<string>>(
                name: "chosen_names",
                table: "pregnancies",
                type: "text[]",
                nullable: false,
                defaultValueSql: "'{}'::text[]");

            migrationBuilder.CreateTable(
                name: "pregnancy_name_votes",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    pregnancy_id = table.Column<Guid>(type: "uuid", nullable: false),
                    user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    baby = table.Column<int>(type: "integer", nullable: false),
                    name = table.Column<string>(type: "character varying(30)", maxLength: 30, nullable: false),
                    key = table.Column<string>(type: "character varying(30)", maxLength: 30, nullable: false),
                    liked = table.Column<bool>(type: "boolean", nullable: false),
                    at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_pregnancy_name_votes", x => x.id);
                    table.ForeignKey(
                        name: "fk_pregnancy_name_votes_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_pregnancy_name_votes_pregnancies_pregnancy_id",
                        column: x => x.pregnancy_id,
                        principalTable: "pregnancies",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_pregnancy_name_votes_users_user_id",
                        column: x => x.user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "pregnancy_names_added",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    pregnancy_id = table.Column<Guid>(type: "uuid", nullable: false),
                    baby = table.Column<int>(type: "integer", nullable: false),
                    name = table.Column<string>(type: "character varying(30)", maxLength: 30, nullable: false),
                    key = table.Column<string>(type: "character varying(30)", maxLength: 30, nullable: false),
                    added_by_user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_pregnancy_names_added", x => x.id);
                    table.ForeignKey(
                        name: "fk_pregnancy_names_added_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_pregnancy_names_added_pregnancies_pregnancy_id",
                        column: x => x.pregnancy_id,
                        principalTable: "pregnancies",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_pregnancy_names_added_users_added_by_user_id",
                        column: x => x.added_by_user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_name_votes_family_id",
                table: "pregnancy_name_votes",
                column: "family_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_name_votes_pregnancy_id_baby_key",
                table: "pregnancy_name_votes",
                columns: new[] { "pregnancy_id", "baby", "key" });

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_name_votes_pregnancy_id_user_id_baby_key",
                table: "pregnancy_name_votes",
                columns: new[] { "pregnancy_id", "user_id", "baby", "key" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_name_votes_user_id",
                table: "pregnancy_name_votes",
                column: "user_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_names_added_added_by_user_id",
                table: "pregnancy_names_added",
                column: "added_by_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_names_added_family_id",
                table: "pregnancy_names_added",
                column: "family_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_names_added_pregnancy_id_baby_key",
                table: "pregnancy_names_added",
                columns: new[] { "pregnancy_id", "baby", "key" },
                unique: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "pregnancy_name_votes");

            migrationBuilder.DropTable(
                name: "pregnancy_names_added");

            migrationBuilder.DropColumn(
                name: "chosen_names",
                table: "pregnancies");
        }
    }
}
