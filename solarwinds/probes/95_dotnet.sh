# @@probe net.suite | documented | Microsoft.Data.SqlClient 5.2 (.NET 8, container) against the TDS port: the client SolarWinds uses is .NET SqlClient [timeout=300]
img=babelfish-sw-dotnet:dev
if ! docker image inspect "$img" >/dev/null 2>&1; then
  docker build -q -t "$img" "$HERE/dotnet" >"$PW/build.log" 2>&1 || { emit FAIL "dotnet image build failed: $(tail -3 "$PW/build.log" | tr '\n' ' ')"; return 0; }
fi
docker run --rm --memory 1g --network host --name "babelfish-sw-dotnet-$$" -e BF_HOST -e BF_PORT -e BF_USER -e BF_PASSWORD "$img" 2>&1 | grep -E '^PROBE_RESULT\||^Unhandled|Error' | head -120
