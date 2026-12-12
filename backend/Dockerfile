FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY backend/src/Hally.Domain/Hally.Domain.csproj backend/src/Hally.Domain/
COPY backend/src/Hally.Infrastructure/Hally.Infrastructure.csproj backend/src/Hally.Infrastructure/
COPY backend/src/Hally.Api/Hally.Api.csproj backend/src/Hally.Api/
RUN dotnet restore backend/src/Hally.Api/Hally.Api.csproj
COPY backend/src backend/src
RUN dotnet publish backend/src/Hally.Api/Hally.Api.csproj -c Release -o /app --no-restore

FROM mcr.microsoft.com/dotnet/aspnet:11.0
WORKDIR /app
COPY --from=build /app .
ENV ASPNETCORE_URLS=http://+:8080
EXPOSE 8080
# Captured photos are stored here (a named volume in docker-compose). Create it owned by the non-root
# app user, or writes fail with permission denied.
RUN mkdir -p /data/documents && chown app:app /data/documents
USER app
ENTRYPOINT ["dotnet", "Hally.Api.dll"]
