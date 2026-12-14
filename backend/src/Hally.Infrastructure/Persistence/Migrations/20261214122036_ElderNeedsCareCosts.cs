using System;
using System.Collections.Generic;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class ElderNeedsCareCosts : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<bool>(
                name: "added_by_person",
                table: "shopping_items",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<Guid>(
                name: "expense_id",
                table: "shopping_items",
                type: "uuid",
                nullable: true);

            migrationBuilder.AddColumn<Guid>(
                name: "for_person_id",
                table: "shopping_items",
                type: "uuid",
                nullable: true);

            migrationBuilder.AddColumn<bool>(
                name: "health",
                table: "shopping_items",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<bool>(
                name: "needed_today",
                table: "shopping_items",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "taken_at",
                table: "shopping_items",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AddColumn<Guid>(
                name: "taken_by_user_id",
                table: "shopping_items",
                type: "uuid",
                nullable: true);

            migrationBuilder.AddColumn<Guid>(
                name: "person_id",
                table: "settlements",
                type: "uuid",
                nullable: true);

            migrationBuilder.AddColumn<bool>(
                name: "repeat_monthly",
                table: "expenses",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<Guid>(
                name: "repeat_of_id",
                table: "expenses",
                type: "uuid",
                nullable: true);

            migrationBuilder.AddColumn<List<int>>(
                name: "weights",
                table: "expenses",
                type: "integer[]",
                nullable: true);

            migrationBuilder.CreateTable(
                name: "care_cost_settings",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    person_id = table.Column<Guid>(type: "uuid", nullable: false),
                    sharer_ids = table.Column<List<Guid>>(type: "uuid[]", nullable: false),
                    weights = table.Column<List<int>>(type: "integer[]", nullable: true),
                    viewer_ids = table.Column<List<Guid>>(type: "uuid[]", nullable: false),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_care_cost_settings", x => x.id);
                    table.ForeignKey(
                        name: "fk_care_cost_settings_children_person_id",
                        column: x => x.person_id,
                        principalTable: "children",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_care_cost_settings_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "ix_shopping_items_expense_id",
                table: "shopping_items",
                column: "expense_id");

            migrationBuilder.CreateIndex(
                name: "ix_shopping_items_for_person_id",
                table: "shopping_items",
                column: "for_person_id");

            migrationBuilder.CreateIndex(
                name: "ix_shopping_items_taken_by_user_id",
                table: "shopping_items",
                column: "taken_by_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_settlements_person_id",
                table: "settlements",
                column: "person_id");

            migrationBuilder.CreateIndex(
                name: "ix_expenses_repeat_of_id",
                table: "expenses",
                column: "repeat_of_id");

            migrationBuilder.CreateIndex(
                name: "ix_care_cost_settings_family_id",
                table: "care_cost_settings",
                column: "family_id");

            migrationBuilder.CreateIndex(
                name: "ix_care_cost_settings_person_id",
                table: "care_cost_settings",
                column: "person_id",
                unique: true);

            migrationBuilder.AddForeignKey(
                name: "fk_settlements_children_person_id",
                table: "settlements",
                column: "person_id",
                principalTable: "children",
                principalColumn: "id",
                onDelete: ReferentialAction.Cascade);

            migrationBuilder.AddForeignKey(
                name: "fk_shopping_items_children_for_person_id",
                table: "shopping_items",
                column: "for_person_id",
                principalTable: "children",
                principalColumn: "id",
                onDelete: ReferentialAction.Cascade);

            migrationBuilder.AddForeignKey(
                name: "fk_shopping_items_expenses_expense_id",
                table: "shopping_items",
                column: "expense_id",
                principalTable: "expenses",
                principalColumn: "id",
                onDelete: ReferentialAction.SetNull);

            migrationBuilder.AddForeignKey(
                name: "fk_shopping_items_users_taken_by_user_id",
                table: "shopping_items",
                column: "taken_by_user_id",
                principalTable: "users",
                principalColumn: "id",
                onDelete: ReferentialAction.SetNull);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropForeignKey(
                name: "fk_settlements_children_person_id",
                table: "settlements");

            migrationBuilder.DropForeignKey(
                name: "fk_shopping_items_children_for_person_id",
                table: "shopping_items");

            migrationBuilder.DropForeignKey(
                name: "fk_shopping_items_expenses_expense_id",
                table: "shopping_items");

            migrationBuilder.DropForeignKey(
                name: "fk_shopping_items_users_taken_by_user_id",
                table: "shopping_items");

            migrationBuilder.DropTable(
                name: "care_cost_settings");

            migrationBuilder.DropIndex(
                name: "ix_shopping_items_expense_id",
                table: "shopping_items");

            migrationBuilder.DropIndex(
                name: "ix_shopping_items_for_person_id",
                table: "shopping_items");

            migrationBuilder.DropIndex(
                name: "ix_shopping_items_taken_by_user_id",
                table: "shopping_items");

            migrationBuilder.DropIndex(
                name: "ix_settlements_person_id",
                table: "settlements");

            migrationBuilder.DropIndex(
                name: "ix_expenses_repeat_of_id",
                table: "expenses");

            migrationBuilder.DropColumn(
                name: "added_by_person",
                table: "shopping_items");

            migrationBuilder.DropColumn(
                name: "expense_id",
                table: "shopping_items");

            migrationBuilder.DropColumn(
                name: "for_person_id",
                table: "shopping_items");

            migrationBuilder.DropColumn(
                name: "health",
                table: "shopping_items");

            migrationBuilder.DropColumn(
                name: "needed_today",
                table: "shopping_items");

            migrationBuilder.DropColumn(
                name: "taken_at",
                table: "shopping_items");

            migrationBuilder.DropColumn(
                name: "taken_by_user_id",
                table: "shopping_items");

            migrationBuilder.DropColumn(
                name: "person_id",
                table: "settlements");

            migrationBuilder.DropColumn(
                name: "repeat_monthly",
                table: "expenses");

            migrationBuilder.DropColumn(
                name: "repeat_of_id",
                table: "expenses");

            migrationBuilder.DropColumn(
                name: "weights",
                table: "expenses");
        }
    }
}
