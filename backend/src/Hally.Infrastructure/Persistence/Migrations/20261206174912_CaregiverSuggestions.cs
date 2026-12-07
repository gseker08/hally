using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class CaregiverSuggestions : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            // Existing caregivers may suggest changes (each still waits for a parent); deletes stay off.
            migrationBuilder.AddColumn<bool>(
                name: "can_propose",
                table: "invitations",
                type: "boolean",
                nullable: false,
                defaultValue: true);

            migrationBuilder.AddColumn<bool>(
                name: "can_propose_delete",
                table: "invitations",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<Guid>(
                name: "created_by_user_id",
                table: "habits",
                type: "uuid",
                nullable: true);

            migrationBuilder.AddColumn<bool>(
                name: "can_propose",
                table: "family_members",
                type: "boolean",
                nullable: false,
                defaultValue: true);

            migrationBuilder.AddColumn<bool>(
                name: "can_propose_delete",
                table: "family_members",
                type: "boolean",
                nullable: false,
                defaultValue: false);

            migrationBuilder.AddColumn<Guid>(
                name: "created_by_user_id",
                table: "chores",
                type: "uuid",
                nullable: true);

            migrationBuilder.CreateTable(
                name: "pending_changes",
                columns: table => new
                {
                    id = table.Column<Guid>(type: "uuid", nullable: false),
                    family_id = table.Column<Guid>(type: "uuid", nullable: false),
                    requested_by_user_id = table.Column<Guid>(type: "uuid", nullable: false),
                    kind = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    child_id = table.Column<Guid>(type: "uuid", nullable: true),
                    target_id = table.Column<Guid>(type: "uuid", nullable: true),
                    title = table.Column<string>(type: "character varying(200)", maxLength: 200, nullable: false),
                    payload = table.Column<string>(type: "jsonb", nullable: false),
                    status = table.Column<string>(type: "character varying(10)", maxLength: 10, nullable: false),
                    decided_by_user_id = table.Column<Guid>(type: "uuid", nullable: true),
                    decided_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    created_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_pending_changes", x => x.id);
                    table.ForeignKey(
                        name: "fk_pending_changes_families_family_id",
                        column: x => x.family_id,
                        principalTable: "families",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_pending_changes_users_decided_by_user_id",
                        column: x => x.decided_by_user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.SetNull);
                    table.ForeignKey(
                        name: "fk_pending_changes_users_requested_by_user_id",
                        column: x => x.requested_by_user_id,
                        principalTable: "users",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "ix_habits_created_by_user_id",
                table: "habits",
                column: "created_by_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_chores_created_by_user_id",
                table: "chores",
                column: "created_by_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_pending_changes_decided_by_user_id",
                table: "pending_changes",
                column: "decided_by_user_id");

            migrationBuilder.CreateIndex(
                name: "ix_pending_changes_family_id_status",
                table: "pending_changes",
                columns: new[] { "family_id", "status" });

            migrationBuilder.CreateIndex(
                name: "ix_pending_changes_requested_by_user_id",
                table: "pending_changes",
                column: "requested_by_user_id");

            migrationBuilder.AddForeignKey(
                name: "fk_chores_users_created_by_user_id",
                table: "chores",
                column: "created_by_user_id",
                principalTable: "users",
                principalColumn: "id",
                onDelete: ReferentialAction.SetNull);

            migrationBuilder.AddForeignKey(
                name: "fk_habits_users_created_by_user_id",
                table: "habits",
                column: "created_by_user_id",
                principalTable: "users",
                principalColumn: "id",
                onDelete: ReferentialAction.SetNull);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropForeignKey(
                name: "fk_chores_users_created_by_user_id",
                table: "chores");

            migrationBuilder.DropForeignKey(
                name: "fk_habits_users_created_by_user_id",
                table: "habits");

            migrationBuilder.DropTable(
                name: "pending_changes");

            migrationBuilder.DropIndex(
                name: "ix_habits_created_by_user_id",
                table: "habits");

            migrationBuilder.DropIndex(
                name: "ix_chores_created_by_user_id",
                table: "chores");

            migrationBuilder.DropColumn(
                name: "can_propose",
                table: "invitations");

            migrationBuilder.DropColumn(
                name: "can_propose_delete",
                table: "invitations");

            migrationBuilder.DropColumn(
                name: "created_by_user_id",
                table: "habits");

            migrationBuilder.DropColumn(
                name: "can_propose",
                table: "family_members");

            migrationBuilder.DropColumn(
                name: "can_propose_delete",
                table: "family_members");

            migrationBuilder.DropColumn(
                name: "created_by_user_id",
                table: "chores");
        }
    }
}
