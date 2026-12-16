# Locate ADB executable
$adbPath = "adb"
if (Test-Path "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe") {
    $adbPath = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
}

# Fetch logs from device
$rawLogs = & $adbPath shell run-as com.healthtribe.app cat app_flutter/perf_logs.json 2>$null

if ($null -eq $rawLogs -or $rawLogs.Count -eq 0) {
    Write-Host "Error: No logs found or device is not connected/authorized." -ForegroundColor Red
    exit 1
}

# Parse and format as a single JSON array
try {
    $parsedLogs = $rawLogs | Where-Object { $_.Trim() -ne "" } | ForEach-Object {
        $_ | ConvertFrom-Json
    }
    $prettyJson = $parsedLogs | ConvertTo-Json -Depth 100
    Write-Output $prettyJson
} catch {
    Write-Host "Error: Failed to parse and format logs as JSON. Raw output might contain invalid characters: $_" -ForegroundColor Red
}
