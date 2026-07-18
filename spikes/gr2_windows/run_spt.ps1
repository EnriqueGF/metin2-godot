Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$batchDir = 'C:\spt-batch'
$receiver = 'http://10.0.2.2:8018'
$runId = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$transcriptPath = Join-Path $batchDir 'batch-run.log'
$errorPath = Join-Path $batchDir 'error.log'
$summaryPath = Join-Path $batchDir 'batch-summary.json'
$exitCode = 1
$transcriptStarted = $false

function Send-Status([string] $message) {
    try {
        Invoke-RestMethod -Uri "$receiver/log" -Method Post -Body "SPT-BATCH $runId $message" -TimeoutSec 5 | Out-Null
    } catch {
        # Recovery from the overlay remains authoritative if guest networking fails.
    }
}

function Upload-Evidence([string] $path, [string] $leaf) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return
    }
    & curl.exe --fail --silent --show-error --connect-timeout 5 --retry 3 --retry-delay 2 --upload-file $path "$receiver/upload/spt-batch-$runId-$leaf"
    if ($LASTEXITCODE -ne 0) {
        throw "curl failed for $leaf with exit code $LASTEXITCODE"
    }
}

function File-Hash([string] $path) {
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
}

try {
    Start-Transcript -LiteralPath $transcriptPath -Force | Out-Null
    $transcriptStarted = $true
    Send-Status 'starting'

    if (Test-Path -LiteralPath (Join-Path $batchDir 'complete.marker')) {
        throw 'The disposable batch overlay already contains a completion marker.'
    }
    $configPath = Join-Path $batchDir 'batch.json'
    $config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($config.schema -ne 'metin2.city_spt_batch' -or $config.schema_version -ne 1) {
        throw 'Unsupported batch manifest schema.'
    }

    & $env:ComSpec /d /c 'C:\spt-batch\build_spt.cmd'
    if ($LASTEXITCODE -ne 0) {
        throw "Extractor build failed with exit code $LASTEXITCODE"
    }

    $results = @()
    $failures = @()
    foreach ($asset in $config.assets) {
      try {
        $assetId = [string] $asset.id
        if ($assetId -notmatch '^[a-z0-9][a-z0-9_-]*$') {
            throw "Unsafe asset id: $assetId"
        }
        $inputPath = Join-Path $batchDir "inputs\$assetId.gr2"
        if (-not (Test-Path -LiteralPath $inputPath -PathType Leaf)) {
            throw "Missing canonical input copy for $assetId"
        }
        $inputHash = File-Hash $inputPath
        if ($inputHash -ne ([string] $asset.source_sha256).ToLowerInvariant()) {
            throw "Canonical input hash mismatch for $assetId"
        }

        $runHashes = @()
        for ($run = 1; $run -le 2; ++$run) {
            $runDir = Join-Path $batchDir "outputs\$assetId\run-$run"
            New-Item -ItemType Directory -Path $runDir -Force | Out-Null
            $jsonPath = Join-Path $runDir 'output.json'
            $logPath = Join-Path $runDir 'extractor.log'
            & (Join-Path $batchDir 'spt_extract.exe') $inputPath $jsonPath 1 *> $logPath
            if ($LASTEXITCODE -ne 0) {
                throw "Extractor failed for $assetId run $run with exit code $LASTEXITCODE"
            }
            if (-not (Test-Path -LiteralPath $jsonPath -PathType Leaf)) {
                throw "Extractor omitted output.json for $assetId run $run"
            }
            $runHashes += [PSCustomObject]@{
                metadata = File-Hash $jsonPath
            }
        }
        if ($runHashes[0].metadata -ne $runHashes[1].metadata) {
            throw "Non-deterministic raw extractor output for $assetId"
        }

        $metadataPath = Join-Path $batchDir "outputs\$assetId\run-1\output.json"
        $metadata = Get-Content -LiteralPath $metadataPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ([string] $metadata.kind -ne 'speedtree') {
            throw "Extractor output is not a speedtree payload for $assetId"
        }
        $results += [PSCustomObject]@{
            id = $assetId
            resource = [string] $asset.resource
            source_physical = [string] $asset.source_physical
            input_sha256 = $inputHash
            metadata_sha256 = $runHashes[0].metadata
            branch_vertices = [int] $metadata.branches.vertex_count
            frond_vertices = [int] $metadata.fronds.vertex_count
            leaves = [int] $metadata.leaves.leaf_count
            deterministic_runs = 2
        }
        Write-Output "BATCH_ASSET_OK id=$assetId leaves=$($metadata.leaves.leaf_count)"
      } catch {
        $failures += [PSCustomObject]@{ id = [string] $asset.id; error = $_.Exception.Message }
        Write-Output "BATCH_ASSET_FAILED id=$($asset.id): $($_.Exception.Message)"
      }
    }

    $summary = [PSCustomObject]@{
        schema = 'metin2.city_spt_batch2_result'
        schema_version = 1
        run_id = $runId
        extractor_build_sha256 = File-Hash (Join-Path $batchDir 'spt_extract.exe')
        speedtree_runtime_sha256 = File-Hash (Join-Path $batchDir 'SpeedTreeRT.dll')
        assets = $results
        failures = $failures
        summary = [PSCustomObject]@{
            assets = $results.Count
            deterministic_assets = @($results | Where-Object { $_.deterministic_runs -eq 2 }).Count
            leaves = [int] (($results | Measure-Object -Property leaves -Sum).Sum)
        }
    }
    $summary | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $summaryPath -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $batchDir 'complete.marker') -Value $runId -Encoding ASCII
    Send-Status "complete assets=$($results.Count)"
    $exitCode = 0
} catch {
    ($_ | Out-String) | Out-File -LiteralPath $errorPath -Append -Encoding UTF8
    Send-Status "failed: $($_.Exception.Message)"
    if ($exitCode -eq 0) {
        $exitCode = 1
    }
} finally {
    if ($transcriptStarted) {
        try { Stop-Transcript | Out-Null } catch {}
    }
    foreach ($evidence in @(
        @($transcriptPath, 'run.log'),
        @((Join-Path $batchDir 'build.log'), 'build.log'),
        @($errorPath, 'error.log'),
        @($summaryPath, 'summary.json')
    )) {
        try { Upload-Evidence $evidence[0] $evidence[1] } catch {}
    }
    Send-Status "finished exit=$exitCode"
    Start-Process -FilePath 'shutdown.exe' -ArgumentList '/s', '/t', '5', '/f' -WindowStyle Hidden
}

exit $exitCode
