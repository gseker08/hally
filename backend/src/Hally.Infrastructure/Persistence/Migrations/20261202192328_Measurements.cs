using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class Measurements : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "measurement_ranges",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    child_id = table.Column<Guid>(type: "uuid", nullable: false),
                    kind = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    min = table.Column<decimal>(type: "numeric(6,1)", precision: 6, scale: 1, nullable: true),
                    max = table.Column<decimal>(type: "numeric(6,1)", precision: 6, scale: 1, nullable: true),
                    min2 = table.Column<decimal>(type: "numeric(6,1)", precision: 6, scale: 1, nullable: true),
                    max2 = table.Column<decimal>(type: "numeric(6,1)", precision: 6, scale: 1, nullable: true),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_measurement_ranges", x => x.id);
                    table.ForeignKey(
                        name: "fk_measurement_ranges_children_child_id",
                        column: x => x.child_id,
                        principalTable: "children",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_measurement_ranges_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateTable(
                name: "measurements",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    child_id = table.Column<Guid>(type: "uuid", nullable: false),
                    kind = table.Column<string>(type: "character varying(16)", maxLength: 16, nullable: false),
                    value = table.Column<decimal>(type: "numeric(6,1)", precision: 6, scale: 1, nullable: false),
                    value2 = table.Column<decimal>(type: "numeric(6,1)", precision: 6, scale: 1, nullable: true),
                    pulse = table.Column<int>(type: "integer", nullable: true),
                    timing = table.Column<string>(type: "character varying(12)", maxLength: 12, nullable: true),
                    measured_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    recorded_by_user_id = table.Column<Guid>(type: "uuid", nullable: true),
                    note = table.Column<string>(type: "character varying(200)", maxLength: 200, nullable: true),
                    out_of_range = table.Column<bool>(type: "boolean", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_measurements", x => x.id);
                    table.ForeignKey(
                        name: "fk_measurements_children_child_id",
                        column: x => x.child_id,
                        principalTable: "children",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_measurements_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_measurements_users_recorded_by_user_id",
                        column: x => x.recorded_by_user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.SetNull);
                });

            migrationBuilder.CreateIndex(
                name: "ix_measurement_ranges_child_id_kind",
                table: "measurement_ranges",
                columns: new[] { "child_id", "kind" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "ix_measurement_ranges_family_id",
                table: "measurement_ranges",
                column: "family_id");

            migrationBuilder.CreateIndex(
                name: "ix_measurements_child_id_kind_measured_at",
                table: "measurements",
                columns: new[] { "child_id", "kind", "measured_at" });

            migrationBuilder.CreateIndex(
                name: "ix_measurements_family_id",
                table: "measurements",
                column: "family_id");

            migrationBuilder.CreateIndex(
                name: "ix_measurements_recorded_by_user_id",
                table: "measurements",
                column: "recorded_by_user_id");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "measurement_ranges");

            migrationBuilder.DropTable(
                name: "measurements");
        }
    }
}
