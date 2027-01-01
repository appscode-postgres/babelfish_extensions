FROM mcr.microsoft.com/dotnet/sdk:8.0
ARG V=7.1.0
WORKDIR /app
COPY bfcopy.csproj .
RUN dotnet restore -p:SqlClientVersion=$V
COPY Program.cs .
RUN dotnet publish -c Release -o /out --no-restore -p:SqlClientVersion=$V
ENTRYPOINT ["dotnet", "/out/bfcopy.dll"]
