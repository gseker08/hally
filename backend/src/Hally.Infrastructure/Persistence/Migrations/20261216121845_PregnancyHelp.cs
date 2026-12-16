using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class PregnancyHelp : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "pregnancy_feelings",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    pregnancy_id = table.Column<Guid>(type: "uuid", nullable: false),
                    day = table.Column<DateOnly>(type: "date", nullable: false),
                    feeling = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    told = table.Column<bool>(type: "boolean", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_pregnancy_feelings", x => x.id);
                    table.ForeignKey(
                        name: "fk_pregnancy_feelings_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_pregnancy_feelings_pregnancies_pregnancy_id",
                        column: x => x.pregnancy_id,
                        principalTable: "pregnancies",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "pregnancy_helps",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    pregnancy_id = table.Column<Guid>(type: "uuid", nullable: false),
                    text = table.Column<string>(type: "character varying(80)", maxLength: 80, nullable: false),
                    day = table.Column<DateOnly>(type: "date", nullable: true),
                    claimed_by_user_id = table.Column<Guid>(type: "uuid", nullable: true),
                    done = table.Column<bool>(type: "boolean", nullable: false),
                    done_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    created_by_user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_pregnancy_helps", x => x.id);
                    table.ForeignKey(
                        name: "fk_pregnancy_helps_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_pregnancy_helps_pregnancies_pregnancy_id",
                        column: x => x.pregnancy_id,
                        principalTable: "pregnancies",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_pregnancy_helps_users_claimed_by_user_id",
                        column: x => x.claimed_by_user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.SetNull);
                });

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_feelings_day",
                table: "pregnancy_feelings",
                column: "day");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_feelings_family_id",
                table: "pregnancy_feelings",
                column: "family_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_feelings_pregnancy_id_day",
                table: "pregnancy_feelings",
                columns: new[] { "pregnancy_id", "day" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_helps_claimed_by_user_id",
                table: "pregnancy_helps",
                column: "claimed_by_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_helps_family_id",
                table: "pregnancy_helps",
                column: "family_id");

            migrationBuilder.CreateIndex(
                name: "ix_pregnancy_helps_pregnancy_id",
                table: "pregnancy_helps",
                column: "pregnancy_id");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "pregnancy_feelings");

            migrationBuilder.DropTable(
                name: "pregnancy_helps");
        }
    }
}
