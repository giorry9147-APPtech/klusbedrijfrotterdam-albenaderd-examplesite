param(
    [string]$RootUrl = "https://klusbedrijfrotterdam.nl/onsbedrijf.html",
    [string]$ProjectDir = "C:\Users\31621\Desktop\klussenbedrijfrotterdam"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Ensure-Dir {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Get-WebContent {
    param([string]$Url)
    try {
        return (Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 45).Content
    }
    catch {
        return $null
    }
}

function Download-File {
    param(
        [Uri]$Uri,
        [string]$Destination
    )
    try {
        $destDir = Split-Path -Parent $Destination
        if ($destDir) {
            Ensure-Dir -Path $destDir
        }
        Invoke-WebRequest -Uri $Uri.AbsoluteUri -OutFile $Destination -UseBasicParsing -TimeoutSec 60
        return $true
    }
    catch {
        return $false
    }
}

function Resolve-AbsoluteUrl {
    param(
        [string]$BaseUrl,
        [string]$RawUrl
    )

    if ([string]::IsNullOrWhiteSpace($RawUrl)) {
        return $null
    }

    $u = $RawUrl.Trim().Trim("'`"")
    if ($u -match "^(#|mailto:|tel:|javascript:|data:)") {
        return $null
    }

    try {
        if ($u -match "^https?://") {
            return [Uri]$u
        }
        return [Uri]::new([Uri]$BaseUrl, $u)
    }
    catch {
        return $null
    }
}

function Extract-UrlsFromHtml {
    param([string]$Html)

    $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    if ([string]::IsNullOrWhiteSpace($Html)) {
        return $set
    }

    $attrMatches = [regex]::Matches($Html, '(?is)(?:src|href)\s*=\s*["'']([^"'']+)["'']')
    foreach ($m in $attrMatches) {
        [void]$set.Add($m.Groups[1].Value)
    }

    $srcsetMatches = [regex]::Matches($Html, '(?is)srcset\s*=\s*["'']([^"'']+)["'']')
    foreach ($m in $srcsetMatches) {
        $parts = $m.Groups[1].Value -split ','
        foreach ($part in $parts) {
            $token = ($part.Trim() -split '\s+')[0]
            if ($token) {
                [void]$set.Add($token)
            }
        }
    }

    $cssUrlMatches = [regex]::Matches($Html, '(?is)url\(\s*["'']?([^"'')]+)["'']?\s*\)')
    foreach ($m in $cssUrlMatches) {
        [void]$set.Add($m.Groups[1].Value)
    }

    return $set
}

function Extract-UrlsFromCss {
    param([string]$Css)

    $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    if ([string]::IsNullOrWhiteSpace($Css)) {
        return $set
    }

    $urlMatches = [regex]::Matches($Css, '(?is)url\(\s*["'']?([^"'')]+)["'']?\s*\)')
    foreach ($m in $urlMatches) {
        [void]$set.Add($m.Groups[1].Value)
    }

    $importMatches = [regex]::Matches($Css, '(?is)@import\s+(?:url\()?["'']?([^"'')\s]+)')
    foreach ($m in $importMatches) {
        [void]$set.Add($m.Groups[1].Value)
    }

    return $set
}

function Extract-UrlsFromJs {
    param(
        [string]$Js,
        [string]$DomainHost
    )

    $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    if ([string]::IsNullOrWhiteSpace($Js)) {
        return $set
    }

    $escapedHost = [regex]::Escape($DomainHost)
    $absPattern = '(?is)https?://' + $escapedHost + '[^"''\s)<>]+'
    $absMatches = [regex]::Matches($Js, $absPattern)
    foreach ($m in $absMatches) {
        [void]$set.Add($m.Value)
    }

    $rootMatches = [regex]::Matches($Js, '(?is)(?<![A-Za-z0-9_\-])/[A-Za-z0-9\-\._~/%\?=&+#]+')
    foreach ($m in $rootMatches) {
        [void]$set.Add($m.Value)
    }

    return $set
}

function Is-LikelyPageUrl {
    param([Uri]$Uri)

    $p = $Uri.AbsolutePath.ToLowerInvariant()
    if ($p -match '\.(css|js|json|xml|txt|jpg|jpeg|png|gif|webp|svg|ico|woff|woff2|ttf|eot|otf|pdf|zip|mp4|webm|mp3|avi|mov|htc)$') {
        return $false
    }

    return $true
}

function Get-AssetType {
    param([Uri]$Uri)

    $p = $Uri.AbsolutePath.ToLowerInvariant()

    if ($p -match '\.css$') { return 'css' }
    if ($p -match '\.js$') { return 'js' }
    if ($p -match '\.(jpg|jpeg|png|gif|webp|svg|ico|bmp|avif)$') { return 'image' }
    if ($p -match '\.(woff|woff2|ttf|eot|otf)$') { return 'font' }
    return 'other'
}

function Get-PageLocalPath {
    param(
        [Uri]$Uri,
        [string]$BaseDir
    )

    $path = $Uri.AbsolutePath

    if ([string]::IsNullOrWhiteSpace($path) -or $path -eq '/') {
        return (Join-Path $BaseDir 'index.html')
    }

    $clean = $path.Trim('/')
    $clean = [regex]::Replace($clean, '\.html?$', '', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)

    if ([string]::IsNullOrWhiteSpace($clean)) {
        return (Join-Path $BaseDir 'index.html')
    }

    $folder = Join-Path $BaseDir ($clean -replace '/', '\\')
    Ensure-Dir -Path $folder
    return (Join-Path $folder 'index.html')
}

function Get-AssetLocalPath {
    param(
        [Uri]$Uri,
        [string]$BaseDir
    )

    $path = $Uri.AbsolutePath
    if ([string]::IsNullOrWhiteSpace($path) -or $path -eq '/') {
        return $null
    }

    $relative = $path.TrimStart('/').Replace('/', '\\')
    $full = Join-Path $BaseDir $relative

    $parent = Split-Path -Parent $full
    if ($parent) {
        Ensure-Dir -Path $parent
    }

    return $full
}

function Get-SitemapUrls {
    param([Uri]$DomainRoot)

    $sitemapCandidates = @(
        [Uri]::new($DomainRoot, '/sitemap.xml').AbsoluteUri,
        [Uri]::new($DomainRoot, '/sitemap_index.xml').AbsoluteUri,
        [Uri]::new($DomainRoot, '/wp-sitemap.xml').AbsoluteUri
    )

    $seenSitemaps = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $queue = [System.Collections.Generic.Queue[string]]::new()
    $pageUrls = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $foundSitemaps = [System.Collections.Generic.List[string]]::new()

    foreach ($cand in $sitemapCandidates) {
        $queue.Enqueue($cand)
    }

    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        if (-not $seenSitemaps.Add($current)) {
            continue
        }

        $content = Get-WebContent -Url $current
        if (-not $content) {
            continue
        }

        try {
            [xml]$xml = $content
        }
        catch {
            continue
        }

        [void]$foundSitemaps.Add($current)

        $urlLocNodes = $xml.SelectNodes("//*[local-name()='url']/*[local-name()='loc']")
        foreach ($n in $urlLocNodes) {
            if ($n -and $n.InnerText) {
                [void]$pageUrls.Add($n.InnerText)
            }
        }

        $sitemapLocNodes = $xml.SelectNodes("//*[local-name()='sitemap']/*[local-name()='loc']")
        foreach ($n in $sitemapLocNodes) {
            if ($n -and $n.InnerText) {
                $queue.Enqueue([string]$n.InnerText)
            }
        }
    }

    return @($foundSitemaps, $pageUrls)
}

function Save-TextFile {
    param(
        [string]$Path,
        [string]$Content
    )

    $dir = Split-Path -Parent $Path
    if ($dir) {
        Ensure-Dir -Path $dir
    }
    [System.IO.File]::WriteAllText($Path, $Content, [System.Text.Encoding]::UTF8)
}

$rootUri = [Uri]$RootUrl
$domainRoot = "{0}://{1}" -f $rootUri.Scheme, $rootUri.Host
$domainRootUri = [Uri]($domainRoot + "/")

Ensure-Dir -Path $ProjectDir

$analysisDir = Join-Path $ProjectDir '_migration'
Ensure-Dir -Path $analysisDir

$homeHtml = Get-WebContent -Url $RootUrl
if (-not $homeHtml) {
    throw "Kon de homepage niet ophalen: $RootUrl"
}

$loadedCss = [regex]::Matches($homeHtml, '(?is)<link[^>]+href=["'']([^"'']+\.css[^"'']*)["'']') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique
$loadedJs = [regex]::Matches($homeHtml, '(?is)<script[^>]+src=["'']([^"'']+\.js[^"'']*)["'']') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique
$inlineStyleCount = ([regex]::Matches($homeHtml, '(?is)<style\b')).Count
$inlineScriptCount = ([regex]::Matches($homeHtml, '(?is)<script\b(?![^>]+src=)')).Count

$cms = 'Unknown'
if ($homeHtml -match '(?is)wp-content|wp-includes|wordpress') { $cms = 'WordPress' }
if ($homeHtml -match '(?is)elementor') { $cms = 'WordPress + Elementor' }
if ($homeHtml -match '(?is)\.cm4all|cm4all') { $cms = 'cm4all website builder' }
if ($homeHtml -match '(?is)wix\.com|wixstatic') { $cms = 'Wix' }
if ($homeHtml -match '(?is)neve') { $cms = 'WordPress + Neve (vermoedelijk)' }

$rootRelativeHints = @('/.cm4all/', '/assets/', '/wp-content/', '/wp-includes/')
$detectedRootRelative = @()
foreach ($hint in $rootRelativeHints) {
    if ($homeHtml -match [regex]::Escape($hint)) {
        $detectedRootRelative += $hint
    }
}

$sitemapResult = Get-SitemapUrls -DomainRoot $domainRootUri
$foundSitemaps = $sitemapResult[0]
$sitemapPageUrls = $sitemapResult[1]

$pageUrlSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
[void]$pageUrlSet.Add($RootUrl)

foreach ($u in $sitemapPageUrls) {
    try {
        $uri = [Uri]$u
        if ($uri.Host -eq $rootUri.Host -and (Is-LikelyPageUrl -Uri $uri)) {
            $normalized = $uri.GetLeftPart([System.UriPartial]::Path)
            [void]$pageUrlSet.Add($normalized)
        }
    }
    catch {
    }
}

if ($pageUrlSet.Count -eq 1) {
    $homeCandidates = Extract-UrlsFromHtml -Html $homeHtml
    foreach ($raw in $homeCandidates) {
        $abs = Resolve-AbsoluteUrl -BaseUrl $RootUrl -RawUrl $raw
        if ($abs -and $abs.Host -eq $rootUri.Host -and (Is-LikelyPageUrl -Uri $abs)) {
            $normalized = $abs.GetLeftPart([System.UriPartial]::Path)
            [void]$pageUrlSet.Add($normalized)
        }
    }
}

$mirroredPages = [System.Collections.Generic.List[string]]::new()
$failedPages = [System.Collections.Generic.List[string]]::new()
$pageFileMap = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)

$assetCandidates = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

foreach ($pageUrl in ($pageUrlSet | Sort-Object)) {
    $html = Get-WebContent -Url $pageUrl
    if (-not $html) {
        [void]$failedPages.Add($pageUrl)
        continue
    }

    $injected = $html
    if ($injected -match '(?is)<head[^>]*>') {
        $injected = [regex]::Replace(
            $injected,
            '(?is)<head([^>]*)>',
            ('<head$1>' + "`r`n" + '<base href="' + $domainRoot + '/">'),
            1
        )
    }

    $pageUri = [Uri]$pageUrl
    $localHtmlPath = Get-PageLocalPath -Uri $pageUri -BaseDir $ProjectDir
    Save-TextFile -Path $localHtmlPath -Content $injected

    [void]$mirroredPages.Add($pageUrl)
    $pageFileMap[$pageUrl] = $localHtmlPath

    $rawUrls = Extract-UrlsFromHtml -Html $injected
    foreach ($raw in $rawUrls) {
        $abs = Resolve-AbsoluteUrl -BaseUrl $pageUrl -RawUrl $raw
        if ($abs -and $abs.Host -eq $rootUri.Host -and -not (Is-LikelyPageUrl -Uri $abs)) {
            $normalized = $abs.GetLeftPart([System.UriPartial]::Path)
            [void]$assetCandidates.Add($normalized)
        }
    }
}

$downloadedAssets = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$failedAssets = [System.Collections.Generic.List[string]]::new()
$assetTypeCounter = @{
    image = 0
    js = 0
    css = 0
    font = 0
    other = 0
}

$cssLocalFiles = [System.Collections.Generic.List[string]]::new()
$jsLocalFiles = [System.Collections.Generic.List[string]]::new()

foreach ($assetUrl in ($assetCandidates | Sort-Object)) {
    try {
        $assetUri = [Uri]$assetUrl
        $localAssetPath = Get-AssetLocalPath -Uri $assetUri -BaseDir $ProjectDir
        if (-not $localAssetPath) {
            continue
        }

        if (Download-File -Uri $assetUri -Destination $localAssetPath) {
            [void]$downloadedAssets.Add($assetUrl)
            $type = Get-AssetType -Uri $assetUri
            $assetTypeCounter[$type] = [int]$assetTypeCounter[$type] + 1

            if ($type -eq 'css') {
                [void]$cssLocalFiles.Add($localAssetPath)
            }
            if ($type -eq 'js') {
                [void]$jsLocalFiles.Add($localAssetPath)
            }
        }
        else {
            [void]$failedAssets.Add($assetUrl)
        }
    }
    catch {
        [void]$failedAssets.Add($assetUrl)
    }
}

$secondaryAssets = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

foreach ($cssFile in ($cssLocalFiles | Select-Object -Unique)) {
    if (-not (Test-Path -LiteralPath $cssFile)) { continue }
    $cssContent = Get-Content -LiteralPath $cssFile -Raw
    $rawUrls = Extract-UrlsFromCss -Css $cssContent
    $baseUrlForCss = $domainRoot + '/' + (($cssFile.Substring($ProjectDir.Length)).TrimStart('\\').Replace('\\', '/'))
    foreach ($raw in $rawUrls) {
        $abs = Resolve-AbsoluteUrl -BaseUrl $baseUrlForCss -RawUrl $raw
        if ($abs -and $abs.Host -eq $rootUri.Host -and -not (Is-LikelyPageUrl -Uri $abs)) {
            [void]$secondaryAssets.Add($abs.GetLeftPart([System.UriPartial]::Path))
        }
    }
}

foreach ($jsFile in ($jsLocalFiles | Select-Object -Unique)) {
    if (-not (Test-Path -LiteralPath $jsFile)) { continue }
    $jsContent = Get-Content -LiteralPath $jsFile -Raw
    $rawUrls = Extract-UrlsFromJs -Js $jsContent -DomainHost $rootUri.Host
    $baseUrlForJs = $domainRoot + '/' + (($jsFile.Substring($ProjectDir.Length)).TrimStart('\\').Replace('\\', '/'))
    foreach ($raw in $rawUrls) {
        $abs = Resolve-AbsoluteUrl -BaseUrl $baseUrlForJs -RawUrl $raw
        if ($abs -and $abs.Host -eq $rootUri.Host -and -not (Is-LikelyPageUrl -Uri $abs)) {
            [void]$secondaryAssets.Add($abs.GetLeftPart([System.UriPartial]::Path))
        }
    }
}

foreach ($assetUrl in ($secondaryAssets | Sort-Object)) {
    if ($downloadedAssets.Contains($assetUrl)) {
        continue
    }

    try {
        $assetUri = [Uri]$assetUrl
        $localAssetPath = Get-AssetLocalPath -Uri $assetUri -BaseDir $ProjectDir
        if (-not $localAssetPath) {
            continue
        }

        if (Download-File -Uri $assetUri -Destination $localAssetPath) {
            [void]$downloadedAssets.Add($assetUrl)
            $type = Get-AssetType -Uri $assetUri
            $assetTypeCounter[$type] = [int]$assetTypeCounter[$type] + 1
        }
        else {
            [void]$failedAssets.Add($assetUrl)
        }
    }
    catch {
        [void]$failedAssets.Add($assetUrl)
    }
}

$rewrittenFiles = [System.Collections.Generic.List[string]]::new()
$domainPatternHttps = [regex]::Escape($domainRoot + '/')
$domainPatternHttp = [regex]::Escape(('http://' + $rootUri.Host + '/'))

$allHtmlFiles = Get-ChildItem -Path $ProjectDir -Recurse -File -Filter *.html | Where-Object { $_.FullName -notlike "*\\_migration\\*" }
$allCssFiles = Get-ChildItem -Path $ProjectDir -Recurse -File -Filter *.css | Where-Object { $_.FullName -notlike "*\\_migration\\*" }
$allJsFiles = Get-ChildItem -Path $ProjectDir -Recurse -File -Filter *.js | Where-Object { $_.FullName -notlike "*\\_migration\\*" }

foreach ($file in $allHtmlFiles) {
    $content = Get-Content -LiteralPath $file.FullName -Raw
    $newContent = $content
    $newContent = [regex]::Replace($newContent, $domainPatternHttps, '/')
    $newContent = [regex]::Replace($newContent, $domainPatternHttp, '/')

    if ($newContent -match '(?is)<base\s+href\s*=\s*["''][^"'']*["'']\s*/?>') {
        $newContent = [regex]::Replace($newContent, '(?is)<base\s+href\s*=\s*["''][^"'']*["'']\s*/?>', '<base href="/">', 1)
    }
    elseif ($newContent -match '(?is)<head[^>]*>') {
        $newContent = [regex]::Replace($newContent, '(?is)<head([^>]*)>', '<head$1>' + "`r`n" + '<base href="/">', 1)
    }

    if ($newContent -ne $content) {
        Save-TextFile -Path $file.FullName -Content $newContent
        [void]$rewrittenFiles.Add($file.FullName)
    }
}

foreach ($file in $allCssFiles) {
    $content = Get-Content -LiteralPath $file.FullName -Raw
    $newContent = $content
    $newContent = [regex]::Replace($newContent, $domainPatternHttps, '/')
    $newContent = [regex]::Replace($newContent, $domainPatternHttp, '/')
    if ($newContent -ne $content) {
        Save-TextFile -Path $file.FullName -Content $newContent
        [void]$rewrittenFiles.Add($file.FullName)
    }
}

foreach ($file in $allJsFiles) {
    $content = Get-Content -LiteralPath $file.FullName -Raw
    $newContent = $content
    $newContent = [regex]::Replace($newContent, $domainPatternHttps, '/')
    $newContent = [regex]::Replace($newContent, $domainPatternHttp, '/')
    if ($newContent -ne $content) {
        Save-TextFile -Path $file.FullName -Content $newContent
        [void]$rewrittenFiles.Add($file.FullName)
    }
}

$verification = [System.Collections.Generic.List[object]]::new()
$remainingAbsoluteRefs = [System.Collections.Generic.List[string]]::new()

foreach ($file in $allHtmlFiles) {
    $content = Get-Content -LiteralPath $file.FullName -Raw
    $issues = [System.Collections.Generic.List[string]]::new()

    if ($content -notmatch '(?is)<base\s+href\s*=\s*["'']/["'']\s*/?>') {
        [void]$issues.Add('Ontbrekende <base href="/">')
    }
    if ($content -notmatch '(?is)<script\b') {
        [void]$issues.Add('Geen script-tag gevonden')
    }
    if ($content -notmatch '(?is)<style\b|<link[^>]+rel=["''][^"'']*stylesheet') {
        [void]$issues.Add('Geen style-blok of stylesheet-link gevonden')
    }
    if (-not $content.TrimEnd().ToLowerInvariant().EndsWith('</html>')) {
        [void]$issues.Add('Bestand eindigt niet met </html>')
    }

    $escapedHost = [regex]::Escape($rootUri.Host)
    if ($content -match ('(?is)https?://' + $escapedHost + '/')) {
        [void]$issues.Add('Bevat nog absolute domein-URL')
        [void]$remainingAbsoluteRefs.Add($file.FullName)
    }

    $verification.Add([pscustomobject]@{
        file = $file.FullName
        issues = @($issues)
        passed = ($issues.Count -eq 0)
    })
}

$analysis = [pscustomobject]@{
    rootUrl = $RootUrl
    domain = $rootUri.Host
    detectedCmsTheme = $cms
    loadedCss = @($loadedCss)
    loadedJs = @($loadedJs)
    inlineStyleCount = $inlineStyleCount
    inlineScriptCount = $inlineScriptCount
    rootRelativeHintsFound = @($detectedRootRelative)
    sitemapUrlsFound = @($foundSitemaps)
    sitemapPageCount = $sitemapPageUrls.Count
}

$filesOverview = [pscustomobject]@{
    mirroredPages = @($mirroredPages)
    failedPages = @($failedPages)
    pageFileMap = $pageFileMap
}

$report = [pscustomobject]@{
    timestamp = (Get-Date).ToString('s')
    summary = [pscustomobject]@{
        mirroredHtmlPages = $mirroredPages.Count
        downloadedAssetsTotal = $downloadedAssets.Count
        downloadedAssetsByType = $assetTypeCounter
        failedPageDownloads = $failedPages.Count
        failedAssetDownloads = $failedAssets.Count
        rewrittenFiles = $rewrittenFiles.Count
        htmlFilesVerified = $allHtmlFiles.Count
        htmlFilesPassedVerification = (@($verification | Where-Object { $_.passed })).Count
    }
    failedPages = @($failedPages)
    failedAssets = @($failedAssets | Select-Object -Unique)
    rewrittenPaths = @($rewrittenFiles | Select-Object -Unique)
    remainingAbsoluteDependenciesOnOwnDomain = @($remainingAbsoluteRefs | Select-Object -Unique)
    externalDependencies = @(
        @($allHtmlFiles | ForEach-Object {
            $c = Get-Content -LiteralPath $_.FullName -Raw
            [regex]::Matches($c, '(?is)https?://[^"''\s<>]+') | ForEach-Object { $_.Value }
        } | Where-Object { $_ -notmatch ('(?is)^https?://' + [regex]::Escape($rootUri.Host) + '/') } | Select-Object -Unique)
    )
    verification = @($verification)
}

$analysisPath = Join-Path $analysisDir 'analysis.json'
$filesPath = Join-Path $analysisDir 'files-overview.json'
$reportPath = Join-Path $analysisDir 'report.json'
$reportTxtPath = Join-Path $analysisDir 'report.txt'

Save-TextFile -Path $analysisPath -Content ($analysis | ConvertTo-Json -Depth 8)
Save-TextFile -Path $filesPath -Content ($filesOverview | ConvertTo-Json -Depth 8)
Save-TextFile -Path $reportPath -Content ($report | ConvertTo-Json -Depth 10)

$txt = @()
$txt += "Migratie rapport"
$txt += "================"
$txt += "Datum: " + (Get-Date)
$txt += "Root URL: " + $RootUrl
$txt += "Domein: " + $rootUri.Host
$txt += "CMS/thema detectie: " + $cms
$txt += ""
$txt += "Sitemaps gevonden:"
if ($foundSitemaps.Count -eq 0) { $txt += "- Geen" } else { $txt += ($foundSitemaps | ForEach-Object { "- $_" }) }
$txt += ""
$txt += "Totaal HTML pagina's gemirrord: " + $mirroredPages.Count
$txt += "Totaal assets gedownload: " + $downloadedAssets.Count
$txt += "  - images: " + $assetTypeCounter.image
$txt += "  - js: " + $assetTypeCounter.js
$txt += "  - css: " + $assetTypeCounter.css
$txt += "  - fonts: " + $assetTypeCounter.font
$txt += "  - other: " + $assetTypeCounter.other
$txt += ""
$txt += "Mislukte pagina-downloads: " + $failedPages.Count
$txt += "Mislukte asset-downloads: " + (@($failedAssets | Select-Object -Unique)).Count
$txt += "Herschreven bestanden: " + (@($rewrittenFiles | Select-Object -Unique)).Count
$txt += "HTML verificatie geslaagd: " + (@($verification | Where-Object { $_.passed })).Count + "/" + $allHtmlFiles.Count
$txt += ""
$txt += "Resterende externe online afhankelijkheden:"
$external = @($report.externalDependencies)
if ($external.Count -eq 0) {
    $txt += "- Geen gedetecteerd"
}
else {
    $txt += ($external | ForEach-Object { "- $_" })
}
$txt += ""
$txt += "Lokaal openen: start een static server in de projectmap, bijvoorbeeld via VS Code Live Server op ./index.html of de gewenste map/index.html."

Save-TextFile -Path $reportTxtPath -Content ($txt -join "`r`n")

Write-Host "Klaar. Rapport: $reportTxtPath"
Write-Host "JSON rapport: $reportPath"
