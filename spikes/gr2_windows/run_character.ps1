Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$batchDir = 'C:\gr2-character'
$receiver = 'http://10.0.2.2:8018'
$runId = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$transcriptPath = Join-Path $batchDir 'batch-run.log'
$errorPath = Join-Path $batchDir 'error.log'
$summaryPath = Join-Path $batchDir 'batch-summary.json'
$exitCode = 1
$transcriptStarted = $false

function Send-Status([string] $message) {
    try {
        Invoke-RestMethod -Uri "$receiver/log" -Method Post -Body "GR2-CHARACTER $runId $message" -TimeoutSec 5 | Out-Null
    } catch {
        # Recovery from the overlay remains authoritative if guest networking fails.
    }
}

function Upload-Evidence([string] $path, [string] $leaf) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return
    }
    & curl.exe --fail --silent --show-error --connect-timeout 5 --retry 3 --retry-delay 2 --upload-file $path "$receiver/upload/gr2-character-$runId-$leaf"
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
        throw 'The disposable character overlay already contains a completion marker.'
    }
    $configPath = Join-Path $batchDir 'batch.json'
    $config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($config.schema -ne 'metin2.character_gr2_batch' -or $config.schema_version -ne 1) {
        throw 'Unsupported character batch manifest schema.'
    }

    & $env:ComSpec /d /c 'C:\gr2-character\build_character.cmd'
    if ($LASTEXITCODE -ne 0) {
        throw "Extractor build failed with exit code $LASTEXITCODE"
    }

    $modelPath = Join-Path $batchDir 'inputs\model.gr2'
    if (-not (Test-Path -LiteralPath $modelPath -PathType Leaf)) {
        throw 'Missing canonical model copy.'
    }
    $modelHash = File-Hash $modelPath
    if ($modelHash -ne ([string] $config.model.source_sha256).ToLowerInvariant()) {
        throw 'Canonical model hash mismatch.'
    }

    $animationArguments = @()
    foreach ($animation in $config.animations) {
        $animationId = [string] $animation.id
        if ($animationId -notmatch '^[a-z0-9][a-z0-9_-]*$') {
            throw "Unsafe animation id: $animationId"
        }
        $animationPath = Join-Path $batchDir "inputs\$animationId.gr2"
        if (-not (Test-Path -LiteralPath $animationPath -PathType Leaf)) {
            throw "Missing canonical animation copy for $animationId"
        }
        $animationHash = File-Hash $animationPath
        if ($animationHash -ne ([string] $animation.source_sha256).ToLowerInvariant()) {
            throw "Canonical animation hash mismatch for $animationId"
        }
        $animationArguments += $animationPath
    }

    $runHashes = @()
    for ($run = 1; $run -le 2; ++$run) {
        $runDir = Join-Path $batchDir "outputs\run-$run"
        New-Item -ItemType Directory -Path $runDir -Force | Out-Null
        $jsonPath = Join-Path $runDir 'output.json'
        $logPath = Join-Path $runDir 'extractor.log'
        # Tolerancia a stderr de Granny (tag antiguo 0x8000000f) solo durante la
        # invocación; exit code + outputs + doble run siguen siendo los árbitros.
        $previousEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        & (Join-Path $batchDir 'gr2_extract_character.exe') $modelPath $jsonPath @animationArguments *> $logPath
        $ErrorActionPreference = $previousEap
        if ($LASTEXITCODE -ne 0) {
            # La cola del extractor.log viaja en el mensaje: es la única
            # evidencia que sale de la overlay cuando la unidad falla.
            $logTail = ''
            if (Test-Path -LiteralPath $logPath -PathType Leaf) {
                $logTail = (Get-Content -LiteralPath $logPath -Tail 5) -join ' | '
            }
            throw "Character extractor failed on run $run with exit code $LASTEXITCODE :: $logTail"
        }
        if (-not (Test-Path -LiteralPath $jsonPath -PathType Leaf)) {
            throw "Extractor omitted output.json on run $run"
        }
        $runHashes += File-Hash $jsonPath
    }
    if ($runHashes[0] -ne $runHashes[1]) {
        throw 'Non-deterministic character extractor output.'
    }

    $metadataPath = Join-Path $batchDir 'outputs\run-1\output.json'
    $metadata = Get-Content -LiteralPath $metadataPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string] $metadata.kind -ne 'character') {
        throw 'Extractor output is not a character payload.'
    }
    $boneCount = [int] $metadata.skeleton.bone_count
    $animationCount = @($metadata.animations).Count
    if ($boneCount -lt 2) {
        throw "Character skeleton has too few bones: $boneCount"
    }
    if ($animationCount -ne @($config.animations).Count) {
        throw "Character export contains $animationCount animations; expected $(@($config.animations).Count)"
    }

    $summary = [PSCustomObject]@{
        schema = 'metin2.character_gr2_batch_result'
        schema_version = 1
        run_id = $runId
        extractor_build_sha256 = File-Hash (Join-Path $batchDir 'gr2_extract_character.exe')
        granny_runtime_sha256 = File-Hash (Join-Path $batchDir 'granny2.dll')
        model_sha256 = $modelHash
        metadata_sha256 = $runHashes[0]
        bones = $boneCount
        meshes = @($metadata.meshes).Count
        animations = $animationCount
        deterministic_runs = 2
    }
    $summary | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $summaryPath -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $batchDir 'complete.marker') -Value $runId -Encoding ASCII
    Send-Status "complete bones=$boneCount animations=$animationCount"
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
