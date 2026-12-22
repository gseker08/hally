using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class SiblingChats : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<Guid>(
                name: "child_b_id",
                table: "message_threads",
                type: "uuid",
                nullable: true);

            migrationBuilder.AddColumn<bool>(
                name: "sibling_chat",
                table: "families",
                type: "boolean",
                nullable: false,
                defaultValue: true); // on for existing families too, like new ones

            migrationBuilder.CreateTable(
                name: "child_read_states",
                columns: table => new
                {
                    thread_id = table.Column<Guid>(type: "uuid", nullable: false),
                    child_id = table.Column<Guid>(type: "uuid", nullable: false),
                    last_read_at = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("pk_child_read_states", x => new { x.thread_id, x.child_id });
                    table.ForeignKey(
                        name: "fk_child_read_states_children_child_id",
                        column: x => x.child_id,
                        principalTable: "children",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "fk_child_read_states_message_threads_thread_id",
                        column: x => x.thread_id,
                        principalTable: "message_threads",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade);
                });

            migrationBuilder.CreateIndex(
                name: "ix_message_threads_child_b_id",
                table: "message_threads",
                column: "child_b_id");

            migrationBuilder.CreateIndex(
                name: "ix_child_read_states_child_id",
                table: "child_read_states",
                column: "child_id");

            migrationBuilder.AddForeignKey(
                name: "fk_message_threads_children_child_b_id",
                table: "message_threads",
                column: "child_b_id",
                principalTable: "children",
                principalColumn: "id",
                onDelete: ReferentialAction.Cascade);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropForeignKey(
                name: "fk_message_threads_children_child_b_id",
                table: "message_threads");

            migrationBuilder.DropTable(
                name: "child_read_states");

            migrationBuilder.DropIndex(
                name: "ix_message_threads_child_b_id",
                table: "message_threads");

            migrationBuilder.DropColumn(
                name: "child_b_id",
                table: "message_threads");

            migrationBuilder.DropColumn(
                name: "sibling_chat",
                table: "families");
        }
    }
}
