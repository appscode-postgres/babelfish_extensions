FROM mcr.microsoft.com/dotnet/sdk:8.0
WORKDIR /app
COPY swprobe.csproj .
RUN dotnet restore
COPY Program.cs .
RUN dotnet publish -c Release -o /out --no-restore
ENTRYPOINT ["dotnet", "/out/swprobe.dll"]
