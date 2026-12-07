using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Hally.Infrastructure.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class VoiceMessages : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "voice_content_type",
                table: "family_messages",
                type: "character varying(40)",
                maxLength: 40,
                nullable: true);

            migrationBuilder.AddColumn<int>(
                name: "voice_duration_ms",
                table: "family_messages",
                type: "integer",
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "voice_key",
                table: "family_messages",
                type: "character varying(120)",
                maxLength: 120,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "voice_waveform",
                table: "family_messages",
                type: "character varying(48)",
                maxLength: 48,
                nullable: true);
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "voice_content_type",
                table: "family_messages");

            migrationBuilder.DropColumn(
                name: "voice_duration_ms",
                table: "family_messages");

            migrationBuilder.DropColumn(
                name: "voice_key",
                table: "family_messages");

            migrationBuilder.DropColumn(
                name: "voice_waveform",
                table: "family_messages");
        }
    }
}
