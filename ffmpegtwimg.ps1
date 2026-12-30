[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [Alias('Input')]
    [ValidateNotNullOrEmpty()]
    [string]$InputPath,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$Output
)

$ErrorActionPreference = 'Stop'

try {
    $uri = $null
    $isUrl = [Uri]::TryCreate($InputPath, [UriKind]::Absolute, [ref]$uri) -and
        $uri.Scheme -in @('http', 'https')

    if (-not $PSBoundParameters.ContainsKey('Output')) {
        if ($isUrl) {
            $name = [Uri]::UnescapeDataString(($uri.AbsolutePath -split '/')[-1])
            if ([string]::IsNullOrWhiteSpace($name) -or
                $name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or
                $name -in @('.', '..')) {
                throw 'URL から有効なファイル名を取得できません。-Output を指定してください。'
            }
        } else {
            $name = [IO.Path]::GetFileName($InputPath)
            if ([string]::IsNullOrWhiteSpace($name)) {
                throw '入力ファイル名を取得できません。'
            }
        }
        $Output = [IO.Path]::ChangeExtension($name, '.mp4')
    }

    $outputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
    if (-not $isUrl) {
        $fullInputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InputPath)
        if ([string]::Equals($fullInputPath, $outputPath, [StringComparison]::OrdinalIgnoreCase)) {
            throw '入力と出力に同じファイルは指定できません。'
        }
    }

    $overwrite = $false
    if (Test-Path -LiteralPath $outputPath) {
        if (-not (Test-Path -LiteralPath $outputPath -PathType Leaf)) {
            throw '出力先はファイルである必要があります。'
        }
        $answer = Read-Host "`"$outputPath`" は既に存在します。上書きしますか？ [y/N]"
        if ($answer -notmatch '^(y|yes)$') {
            Write-Host 'キャンセルしました。'
            exit 0
        }
        $overwrite = $true
    }

    $ffmpeg = Get-Command ffmpeg -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $lastModified = $null
    if ($isUrl) {
        try {
            $response = Invoke-WebRequest -Uri $uri -Method Head -UseBasicParsing -TimeoutSec 15 -ErrorAction Stop
            $header = @($response.Headers['Last-Modified'])[0]
            if ($header) {
                $parsed = [DateTimeOffset]::MinValue
                if ([DateTimeOffset]::TryParse($header, [Globalization.CultureInfo]::InvariantCulture,
                    [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$parsed)) {
                    $lastModified = $parsed
                }
            }
        } catch {
            # HEAD が利用できなくても変換を続行する。
        }
    }

    $overwriteOption = if ($overwrite) { '-y' } else { '-n' }
    $ffmpegArgs = @('-nostdin', $overwriteOption, '-i', $InputPath, '-c', 'copy', '-bsf:a', 'aac_adtstoasc', $outputPath)
    & $ffmpeg.Source @ffmpegArgs
    if ($LASTEXITCODE -ne 0) {
        throw "ffmpeg が失敗しました (終了コード $LASTEXITCODE)。途中の出力ファイルは削除しません。"
    }
    if (-not (Test-Path -LiteralPath $outputPath -PathType Leaf)) {
        throw 'ffmpeg の出力ファイルが見つかりません。'
    }
    if ($null -ne $lastModified) {
        (Get-Item -LiteralPath $outputPath).LastWriteTimeUtc = $lastModified.UtcDateTime
    }
    Write-Host "保存しました: $outputPath"
} catch {
    Write-Error $_ -ErrorAction Continue
    exit 1
}
