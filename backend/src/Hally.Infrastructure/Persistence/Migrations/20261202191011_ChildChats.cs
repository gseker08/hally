using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class ChildChats : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<Guid>(
                name: "child_id",
                table: "message_threads",
                type: "uuid",
                nullable: true);

            migrationBuilder.AddColumn<DateTimeOffset>(
                name: "child_read_at",
                table: "message_threads",
                type: "timestamp with time zone",
                nullable: true);

            migrationBuilder.AlterColumn<Guid>(
                name: "sender_user_id",
                table: "family_messages",
                type: "uuid",
                nullable: true,
                oldClrType: typeof(Guid),
                oldType: "uuid");

            migrationBuilder.AddColumn<Guid>(
                name: "sender_child_id",
                table: "family_messages",
                type: "uuid",
                nullable: true);

            migrationBuilder.CreateIndex(
                name: "ix_message_threads_child_id",
                table: "message_threads",
                column: "child_id");

            migrationBuilder.CreateIndex(
                name: "ix_family_messages_sender_child_id",
                table: "family_messages",
                column: "sender_child_id");

            migrationBuilder.AddForeignKey(
                name: "fk_family_messages_children_sender_child_id",
                table: "family_messages",
                column: "sender_child_id",
                principalTable: "children",
                principalColumn: "id",
                onDelete: ReferentialAction.Cascade);

            migrationBuilder.AddForeignKey(
                name: "fk_message_threads_children_child_id",
                table: "message_threads",
                column: "child_id",
                principalTable: "children",
                principalColumn: "id",
                onDelete: ReferentialAction.Cascade);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropForeignKey(
                name: "fk_family_messages_children_sender_child_id",
                table: "family_messages");

            migrationBuilder.DropForeignKey(
                name: "fk_message_threads_children_child_id",
                table: "message_threads");

            migrationBuilder.DropIndex(
                name: "ix_message_threads_child_id",
                table: "message_threads");

            migrationBuilder.DropIndex(
                name: "ix_family_messages_sender_child_id",
                table: "family_messages");

            migrationBuilder.DropColumn(
                name: "child_id",
                table: "message_threads");

            migrationBuilder.DropColumn(
                name: "child_read_at",
                table: "message_threads");

            migrationBuilder.DropColumn(
                name: "sender_child_id",
                table: "family_messages");

            migrationBuilder.AlterColumn<Guid>(
                name: "sender_user_id",
                table: "family_messages",
                type: "uuid",
                nullable: false,
                defaultValue: new Guid("00000000-0000-0000-0000-000000000000"),
                oldClrType: typeof(Guid),
                oldType: "uuid",
                oldNullable: true);
        }
    }
}
