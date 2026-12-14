$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-Location (Join-Path $PSScriptRoot '..')
$version = (Get-Content Windows/package.json -Raw | ConvertFrom-Json).version
$temp = Join-Path ([IO.Path]::GetTempPath()) ("desk-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $temp | Out-Null
try {
    $env:ENGINE_DIR = $temp
    $archive = Join-Path $temp 'tectonic.zip'
    curl.exe -fLsS --retry 4 'https://github.com/tectonic-typesetting/tectonic/releases/download/tectonic%400.17.0/tectonic-0.17.0-x86_64-pc-windows-msvc.zip' -o $archive
    if ((Get-FileHash $archive -Algorithm SHA256).Hash -ne 'f61ce51f0b0ade1015b7de7ef368541c5424e9756ecbd0d7af97d6d48030845f') {
        throw 'Tectonic checksum mismatch'
    }
    Expand-Archive $archive -DestinationPath $temp
    & "$temp/tectonic.exe" --version
    npm --prefix Windows run package
    if (Test-Path 'Windows/out/LaTeX Desk/resources/texlive*.zip') { throw 'Unexpected embedded TeX archive' }
    $env:TECTONIC_CACHE_DIR = Join-Path $temp 'cold'
    New-Item -ItemType Directory -Path $env:TECTONIC_CACHE_DIR | Out-Null
    $env:DESK_TEST_LOG = Join-Path $temp 'smoke.txt'
    $exe = Resolve-Path 'Windows/out/LaTeX Desk/LaTeX Desk.exe'
    $process = Start-Process -FilePath $exe.Path -ArgumentList '--smoke' -PassThru
    if (!$process.WaitForExit(960000)) {
        Stop-Process -Id $process.Id -Force
        throw 'Packaged application timed out'
    }
    $result = Get-Content $env:DESK_TEST_LOG -Raw
    if ($process.ExitCode -ne 0 -or $result -ne 'LaTeX Desk smoke OK') { throw $result }
    Write-Output $result
    if ($env:TEX_CHECKSUM_FILE) {
        $pin = 'Windows/out/LaTeX Desk/resources/app/texlive-v33.sha256'
        if ((Get-FileHash $pin).Hash -ne (Get-FileHash $env:TEX_CHECKSUM_FILE).Hash) { throw 'Wrong TeX resource checksum' }
        $bundle = (Resolve-Path 'offline/texlive-v33.zip').Path
        $uri = [System.Uri]::new($bundle).AbsoluteUri
        $engine = (Resolve-Path 'Windows/out/LaTeX Desk/resources/tectonic.exe').Path
        Push-Location $temp
        try {
            '\documentclass{article}\begin{document}Test $x^2$\end{document}' | Set-Content test.tex -Encoding ascii
            & $engine --only-cached --untrusted test.tex
            if (!(Test-Path test.pdf)) { throw 'Cached compilation failed' }
            $env:TECTONIC_CACHE_DIR = Join-Path $temp 'full'
            New-Item -ItemType Directory -Path full | Out-Null
            & $engine --only-cached --untrusted --bundle $uri --outdir full test.tex
            if (!(Test-Path full/test.pdf)) { throw 'Offline compilation failed' }
        } finally { Pop-Location }
    }
    $dest = Join-Path $PWD "dist/LaTeX-Desk-$version-Windows-x64.zip"
    New-Item -ItemType Directory -Force -Path dist | Out-Null
    if (Test-Path $dest) { Remove-Item $dest }
    Push-Location Windows/out
    try {
        7z a -tzip -mx=1 -bso0 $dest 'LaTeX Desk'
        7z t -bso0 $dest
    } finally { Pop-Location }
} catch {
    Write-Output "::error::$($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber)"
    throw
} finally {
    Remove-Item -Recurse -Force $temp
}
