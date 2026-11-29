# run_pipeline.ps1 : runs bronze -> silver -> gold -> tests. Re-runnable. No hard-coded paths or servers.
param(
    [Parameter(Mandatory)] [string] $ServerName,
    [Parameter(Mandatory)] [string] $RawDataPath,
    [string] $DatabaseName = 'olist_dwh'
)
$ErrorActionPreference = 'Stop'
$sqlDir = Join-Path $PSScriptRoot '..\sql'
$runId  = [guid]::NewGuid().ToString()

function Invoke-Sql([string]$Query, [string]$File) {
    $common = @('-S', $ServerName, '-E', '-C', '-b')
    if ($File) { & sqlcmd @common -i $File } else { & sqlcmd @common -d $DatabaseName -Q $Query }
    if ($LASTEXITCODE -ne 0) { throw "sqlcmd failed (exit $LASTEXITCODE)" }
}

try {
    foreach ($f in '00_create_database.sql','01_bronze.sql','02_silver.sql','03_gold.sql','04_data_quality_tests.sql') {
        Invoke-Sql -File (Join-Path $sqlDir $f)                       # object creation is idempotent
    }
    if (-not (Test-Path -LiteralPath $RawDataPath -PathType Container)) { throw "RawDataPath not found: $RawDataPath" }
    $safePath = $RawDataPath.Replace("'", "''")                       # escape quotes before it goes into T-SQL
    Invoke-Sql "EXEC bronze.load_all @raw_path = N'$safePath', @run_id = '$runId'"
    Invoke-Sql "EXEC silver.load_all @run_id = '$runId'"
    Invoke-Sql "EXEC gold.load_all   @run_id = '$runId'"
    Invoke-Sql "EXEC audit.run_data_quality_tests"
    Invoke-Sql "INSERT audit.etl_run_log(run_id,layer_name,step_name,status) VALUES ('$runId','pipeline','run_pipeline','success')"
    Write-Host "Pipeline succeeded. run_id=$runId"
}
catch {
    & sqlcmd -S $ServerName -E -C -d $DatabaseName -Q "INSERT audit.etl_run_log(run_id,layer_name,step_name,status,message) VALUES ('$runId','pipeline','run_pipeline','failed',N'$($_.Exception.Message.Replace("'","''"))')" | Out-Null
    Write-Error "Pipeline failed: $($_.Exception.Message)"
    exit 1
}
