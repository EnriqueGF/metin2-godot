Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$spikeDir = 'C:\gr2-spike'
$receiver = 'http://10.0.2.2:8018'
$runId = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$transcriptPath = Join-Path $spikeDir 'run.log'
$errorPath = Join-Path $spikeDir 'error.log'
$exitCode = 1
$transcriptStarted = $false

function Send-Status([string] $message) {
    try {
        $body = "GR2 $runId $message"
        Invoke-RestMethod -Uri "$receiver/log" -Method Post -Body $body -TimeoutSec 5 | Out-Null
    } catch {
        # The build must remain useful even if the host receiver is not ready.
    }
}

function Upload-Artifact([string] $path) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return
    }

    $leaf = Split-Path -Leaf $path
    $remoteName = "gr2-spike-$runId-$leaf"
    & curl.exe --fail --silent --show-error --connect-timeout 5 --retry 3 --retry-delay 2 --upload-file $path "$receiver/upload/$remoteName"
    if ($LASTEXITCODE -ne 0) {
        throw "curl failed for $leaf with exit code $LASTEXITCODE"
    }
}

try {
    Start-Transcript -LiteralPath $transcriptPath -Force | Out-Null
    $transcriptStarted = $true
    Send-Status 'starting'

    if (Test-Path -LiteralPath (Join-Path $spikeDir 'complete.marker')) {
        Write-Output 'The spike already completed in this overlay; nothing to rebuild.'
        Send-Status 'already complete'
        $exitCode = 0
    } else {
        $requiredFiles = @(
            'build_and_run.cmd',
            'gr2_extract.cpp',
            'granny2.dll',
            'input.gr2',
            'lib\granny24.lib',
            'include\granny.h',
            'include\granny24.h'
        )

        foreach ($relativePath in $requiredFiles) {
            $candidate = Join-Path $spikeDir $relativePath
            if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
                throw "Missing injected payload: $relativePath"
            }
        }

        # PowerShell 5.1 can wait indefinitely when Start-Process combines
        # -Wait, -NoNewWindow and redirected native streams inherited by the
        # MSVC toolchain. The batch already writes build/extractor logs, so run
        # cmd synchronously without an extra redirected pipe.
        & $env:ComSpec /d /c 'C:\gr2-spike\build_and_run.cmd'
        $exitCode = $LASTEXITCODE
        if ($exitCode -ne 0) {
            throw "Build/extraction workflow failed with exit code $exitCode"
        }

        foreach ($expectedOutput in @('output.obj', 'output.mtl', 'output.json')) {
            $candidate = Join-Path $spikeDir $expectedOutput
            if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) {
                throw "Extractor returned success but did not create $expectedOutput"
            }
        }

        Set-Content -LiteralPath (Join-Path $spikeDir 'complete.marker') -Value $runId -Encoding ASCII
        Send-Status 'extraction complete'
    }
} catch {
    $message = $_ | Out-String
    $message | Out-File -LiteralPath $errorPath -Append -Encoding UTF8
    Send-Status "failed: $($_.Exception.Message)"
    if ($exitCode -eq 0) {
        $exitCode = 1
    }
} finally {
    if ($transcriptStarted) {
        try { Stop-Transcript | Out-Null } catch {}
    }

    $artifacts = @(
        'run.log',
        'error.log',
        'build.log',
        'extractor.log',
        'output.obj',
        'output.mtl',
        'output.json'
    )
    foreach ($artifact in $artifacts) {
        try {
            Upload-Artifact (Join-Path $spikeDir $artifact)
        } catch {
            # All artifacts also remain inside the overlay for offline recovery.
        }
    }

    Send-Status "finished exit=$exitCode"
    Start-Process -FilePath 'shutdown.exe' -ArgumentList '/s', '/t', '5', '/f' -WindowStyle Hidden
}

exit $exitCode
