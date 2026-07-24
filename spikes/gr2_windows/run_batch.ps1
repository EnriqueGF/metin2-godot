Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$batchDir = 'C:\gr2-batch'
$receiver = 'http://10.0.2.2:8018'
$runId = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$transcriptPath = Join-Path $batchDir 'batch-run.log'
$errorPath = Join-Path $batchDir 'error.log'
$summaryPath = Join-Path $batchDir 'batch-summary.json'
$exitCode = 1
$transcriptStarted = $false

function Send-Status([string] $message) {
    try {
        Invoke-RestMethod -Uri "$receiver/log" -Method Post -Body "GR2-BATCH $runId $message" -TimeoutSec 5 | Out-Null
    } catch {
        # Recovery from the overlay remains authoritative if guest networking fails.
    }
}

function Upload-Evidence([string] $path, [string] $leaf) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return
    }
    & curl.exe --fail --silent --show-error --connect-timeout 5 --retry 3 --retry-delay 2 --upload-file $path "$receiver/upload/gr2-batch-$runId-$leaf"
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
    if ($config.schema -ne 'metin2.city_gr2_rigid_batch' -or $config.schema_version -ne 1) {
        throw 'Unsupported batch manifest schema.'
    }

    & $env:ComSpec /d /c 'C:\gr2-batch\build_batch.cmd'
    if ($LASTEXITCODE -ne 0) {
        throw "Extractor build failed with exit code $LASTEXITCODE"
    }

    $results = @()
    foreach ($asset in $config.assets) {
        $assetId = [string] $asset.id
        if ($assetId -notmatch '^[a-z0-9][a-z0-9_-]*$') {
            throw "Unsafe asset id: $assetId"
        }
        try {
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
            $objPath = Join-Path $runDir 'output.obj'
            $jsonPath = Join-Path $runDir 'output.json'
            $mtlPath = Join-Path $runDir 'output.mtl'
            $logPath = Join-Path $runDir 'extractor.log'
            # Granny avisa por stderr en los GR2 con tag antiguo (0x8000000f,
            # "Automatic conversion will be attempted"); con EAP=Stop ese stderr
            # aborta aunque esté redirigido. Se tolera SOLO durante la invocación:
            # el exit code, la presencia de outputs y el doble run determinista
            # siguen siendo los árbitros.
            $previousEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            & (Join-Path $batchDir 'gr2_extract.exe') $inputPath $objPath $jsonPath $mtlPath *> $logPath
            $ErrorActionPreference = $previousEap
            if ($LASTEXITCODE -ne 0) {
                throw "Extractor failed for $assetId run $run with exit code $LASTEXITCODE"
            }
            foreach ($outputPath in @($objPath, $mtlPath, $jsonPath)) {
                if (-not (Test-Path -LiteralPath $outputPath -PathType Leaf)) {
                    throw "Extractor omitted $(Split-Path -Leaf $outputPath) for $assetId run $run"
                }
            }
            $runHashes += [PSCustomObject]@{
                obj = File-Hash $objPath
                mtl = File-Hash $mtlPath
                metadata = File-Hash $jsonPath
            }
        }
        if (
            $runHashes[0].obj -ne $runHashes[1].obj -or
            $runHashes[0].mtl -ne $runHashes[1].mtl -or
            $runHashes[0].metadata -ne $runHashes[1].metadata
        ) {
            throw "Non-deterministic raw extractor output for $assetId"
        }

        $metadataPath = Join-Path $batchDir "outputs\$assetId\run-1\output.json"
        $metadata = Get-Content -LiteralPath $metadataPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $rigidMeshes = @($metadata.meshes | Where-Object { $_.rigid -eq $true }).Count
        if ($rigidMeshes -ne @($metadata.meshes).Count) {
            throw "Extractor accepted a non-rigid mesh for $assetId"
        }
        $materialBindings = 0
        $materialGroups = 0
        foreach ($mesh in $metadata.meshes) {
            $materialBindings += @($mesh.materials).Count
            $materialGroups += @($mesh.triangle_groups).Count
        }
        $results += [PSCustomObject]@{
            id = $assetId
            status = 'ok'
            resource = [string] $asset.resource
            source_physical = [string] $asset.source_physical
            input_sha256 = $inputHash
            obj_sha256 = $runHashes[0].obj
            mtl_sha256 = $runHashes[0].mtl
            metadata_sha256 = $runHashes[0].metadata
            meshes = [int] $metadata.totals.meshes
            rigid_meshes = $rigidMeshes
            vertices = [int] $metadata.totals.vertices
            indices = [int] $metadata.totals.indices
            triangles = [int] $metadata.totals.triangles
            material_bindings = $materialBindings
            material_groups = $materialGroups
            deterministic_runs = 2
        }
        Write-Output "BATCH_ASSET_OK id=$assetId triangles=$($metadata.totals.triangles)"
        } catch {
            # Un asset rechazado (p. ej. malla deformable, exit 2) no invalida
            # el lote: queda como failed en el summary y el host lo pone en
            # cuarentena. Sin cajas silenciosas: el motivo queda registrado.
            $results += [PSCustomObject]@{
                id = $assetId
                status = 'failed'
                resource = [string] $asset.resource
                source_physical = [string] $asset.source_physical
                error = $_.Exception.Message
            }
            Write-Output "BATCH_ASSET_FAILED id=$assetId reason=$($_.Exception.Message)"
        }
    }

    $summary = [PSCustomObject]@{
        schema = 'metin2.city_gr2_rigid_batch_result'
        schema_version = 1
        run_id = $runId
        extractor_build_sha256 = File-Hash (Join-Path $batchDir 'gr2_extract.exe')
        granny_runtime_sha256 = File-Hash (Join-Path $batchDir 'granny2.dll')
        assets = $results
        summary = [PSCustomObject]@{
            assets = $results.Count
            ok_assets = @($results | Where-Object { $_.status -eq 'ok' }).Count
            failed_assets = @($results | Where-Object { $_.status -eq 'failed' }).Count
            deterministic_assets = @($results | Where-Object { $_.PSObject.Properties['deterministic_runs'] -and $_.deterministic_runs -eq 2 }).Count
            triangles = [int] (($results | Where-Object { $_.status -eq 'ok' } | Measure-Object -Property triangles -Sum).Sum)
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
