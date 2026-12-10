# Hally.AiEval

Runs the real photo-reading and assistant prompts against one or more models and writes a Markdown report with
pass/fail per check, the answers, token use (incl. cached tokens) and the cost per call. It spends a few cents.

```bash
# from backend/tools/Hally.AiEval, with AI_API_KEY (and optionally AI_BASE_URL) in the environment
dotnet run -- --models gpt-4.1-mini,gpt-6-luna,gpt-5.6-luna --image ../../../docs/samples/okul-duyurusu.png --out report.md
```

Without the .NET SDK, Docker works (Windows PowerShell, from the repository root):

```powershell
docker run --rm -v "${PWD}:/src" -w /src/backend/tools/Hally.AiEval --env-file .env mcr.microsoft.com/dotnet/sdk:10.0 `
  dotnet run -- --models gpt-4.1-mini,gpt-6-luna,gpt-5.6-luna --image /src/docs/samples/okul-duyurusu.png --out /src/ai-eval-report.md
```

"Today" is fixed to 2026-11-24 so the sample notice's dates are in the future.
