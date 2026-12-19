param(
    [string]$ApiProxyTarget
)

$ErrorActionPreference = 'Stop'
$frontend = Join-Path $PSScriptRoot 'admin-ui'
$logs = Join-Path $PSScriptRoot 'target'
$uiUrl = 'http://127.0.0.1:5173'
if ($env:DEV_TLS_KEY -and $env:DEV_TLS_CERT) { $uiUrl = 'https://127.0.0.1:5173' }
New-Item -ItemType Directory -Force -Path $logs | Out-Null

function Get-Response([string]$Url) {
    try {
        Invoke-WebRequest -Uri $Url -TimeoutSec 2 -ErrorAction Stop
    } catch {
        $null
    }
}

function Assert-PortFree([int]$Port) {
    $socket = [System.Net.Sockets.TcpClient]::new()
    try {
        $task = $socket.ConnectAsync('127.0.0.1', $Port)
        if ($task.Wait(500) -and $socket.Connected) {
            throw "端口 $Port 已被占用，请先关闭现有服务。"
        }
    } catch [System.AggregateException] {
        if ($_.Exception.InnerException -isnot [System.Net.Sockets.SocketException]) { throw }
    } finally {
        $socket.Dispose()
    }
}

function Start-ServiceProcess([string]$Name, [string]$Executable, [string[]]$Arguments, [string]$Directory) {
    $stdout = Join-Path $logs "$Name.log"
    $stderr = Join-Path $logs "$Name-error.log"
    Start-Process -FilePath $Executable -ArgumentList $Arguments -WorkingDirectory $Directory `
        -WindowStyle Hidden -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
}

function Wait-Service([string]$Url, $Process, [string]$Name) {
    for ($attempt = 0; $attempt -lt 40; $attempt++) {
        if ($Process.HasExited) { break }
        if (Get-Response $Url) { return }
        Start-Sleep -Milliseconds 500
    }
    throw "$Name 启动失败，请查看 $logs 下的 $Name 日志。"
}

if (-not $ApiProxyTarget) {
    $ApiProxyTarget = $env:API_PROXY_TARGET
}
if (-not $ApiProxyTarget) {
    $ApiProxyTarget = 'http://127.0.0.1:8080'
}
$env:API_PROXY_TARGET = $ApiProxyTarget.TrimEnd('/')
$localApi = $env:API_PROXY_TARGET -eq 'http://127.0.0.1:8080'

if ($localApi -and -not (Get-Response "$ApiProxyTarget/healthz")) {
    Assert-PortFree 8080
    if ($null -ne $env:RHYTHM_MFA_KEY -and $env:RHYTHM_MFA_KEY.Length -lt 12) {
        throw 'RHYTHM_MFA_KEY 至少需要 12 个字符。已绑定 MFA 时请使用原加密密钥。'
    }
    $passwordRule = '管理员密码至少需要 12 个字符，UTF-8 编码后最多 72 字节。'
    $promptForPassword = -not $env:RHYTHM_ADMIN_PASSWORD
    do {
        $password = if ($promptForPassword) {
            Read-Host "$passwordRule 请输入本地管理员密码（已绑定 MFA 时请使用原密码）" -MaskInput
        } else { $env:RHYTHM_ADMIN_PASSWORD }
        $valid = $password.Length -ge 12 -and [Text.Encoding]::UTF8.GetByteCount($password) -le 72
        if (-not $valid) {
            if (-not $promptForPassword) { throw "RHYTHM_ADMIN_PASSWORD 配置无效。$passwordRule" }
            Write-Warning $passwordRule
        }
    } until ($valid)
    $env:RHYTHM_ADMIN_PASSWORD = $password

    $javaHome = $env:JAVA_HOME
    $bundledJava = 'C:\Program Files\JetBrains\RustRover 2025.2.3\jbr'
    if (-not $javaHome -and (Test-Path (Join-Path $bundledJava 'bin/java.exe'))) {
        $javaHome = $bundledJava
    }
    $java = if ($javaHome) { Join-Path $javaHome 'bin/java.exe' } else { (Get-Command java -ErrorAction Stop).Source }
    $javaInfo = if (Test-Path $java) { & $java --version | Select-Object -First 1 }
    if ($javaInfo -notmatch '\s21(?:\.|\s|$)' -and (Test-Path (Join-Path $bundledJava 'bin/java.exe'))) {
        $javaHome = $bundledJava
        $java = Join-Path $javaHome 'bin/java.exe'
        $javaInfo = & $java --version | Select-Object -First 1
    }
    if ($javaInfo -notmatch '\s21(?:\.|\s|$)') { throw '请把 JAVA_HOME 指向 Java 21。' }
    if ($javaHome) { $env:JAVA_HOME = $javaHome }

    $jar = Join-Path $logs 'beatpeck-server-0.1.0.jar'
    $needsBuild = -not (Test-Path $jar)
    if (-not $needsBuild) {
        $builtAt = (Get-Item $jar).LastWriteTimeUtc
        $changed = Get-ChildItem (Join-Path $PSScriptRoot 'src') -File -Recurse |
            Where-Object { $_.LastWriteTimeUtc -gt $builtAt } | Select-Object -First 1
        $needsBuild = $null -ne $changed -or (Get-Item (Join-Path $PSScriptRoot 'pom.xml')).LastWriteTimeUtc -gt $builtAt
    }
    if ($needsBuild) {
        $maven = Get-Command mvn -ErrorAction SilentlyContinue
        $tools = Join-Path $env:TEMP 'rhythm-cop-build-tools'
        $mavenArgs = @('-B', '-f', (Join-Path $PSScriptRoot 'pom.xml'), 'package')
        if ($maven) {
            $mavenExe = $maven.Source
        } else {
            $mavenExe = Join-Path $tools 'apache-maven-3.9.11/bin/mvn.cmd'
            if (-not (Test-Path $mavenExe)) { throw '请安装 Maven，或把 mvn 加到 PATH。' }
            $mavenArgs += "-Dmaven.repo.local=$(Join-Path $tools 'repository')"
        }
        & $mavenExe @mavenArgs
        if ($LASTEXITCODE -ne 0) { throw '后端构建失败。' }
    }
    if (-not $env:RHYTHM_SCORE_WORKER_URL -and -not $env:BEATPECK_NODE) {
        $env:BEATPECK_NODE = (Get-Command node -ErrorAction Stop).Source
    }
    if (-not $env:RHYTHM_SCORE_WORKER_URL -and -not $env:RHYTHM_SCORE_PARSER) {
        $project = Split-Path -Parent $PSScriptRoot
        $scoreTools = Join-Path $project 'tools/score_import'
        $parser = Join-Path $logs 'score-parser.exe'
        if (-not (Test-Path (Join-Path $scoreTools 'node_modules/@coderline/alphatab'))) {
            npm ci --prefix $scoreTools
            if ($LASTEXITCODE -ne 0) { throw '乐谱解析依赖安装失败。' }
        }
        $compiledAt = if (Test-Path $parser) { (Get-Item $parser).LastWriteTimeUtc } else { [datetime]::MinValue }
        $inputs = @((Get-Item (Join-Path $scoreTools 'parse_score.dart')), (Get-Item (Join-Path $project 'pubspec.lock')))
        $inputs += Get-ChildItem (Join-Path $project 'lib/src') -Recurse -Filter '*.dart'
        if ($inputs | Where-Object { $_.LastWriteTimeUtc -gt $compiledAt } | Select-Object -First 1) {
            Push-Location $project
            try {
                if (-not (Test-Path '.dart_tool/package_config.json')) {
                    flutter pub get
                    if ($LASTEXITCODE -ne 0) { throw 'Dart 依赖安装失败。' }
                }
                dart compile exe tools/score_import/parse_score.dart -o $parser
                if ($LASTEXITCODE -ne 0) { throw '乐谱解析器构建失败。' }
            } finally {
                Pop-Location
            }
        }
        $env:RHYTHM_SCORE_PARSER = $parser
        $env:RHYTHM_SCORE_TOOLS = $scoreTools
    }
    $api = Start-ServiceProcess 'local-server' $java @('-jar', ('"' + $jar + '"'), '--spring.profiles.active=local', '--server.port=8080') $PSScriptRoot
    Wait-Service "$ApiProxyTarget/healthz" $api 'local-server'
}

$existing = Get-Response $uiUrl
if ($existing) {
    if ($existing.Content -notmatch 'BeatPeck 管理台') { throw '5173 端口正在运行其他网站。' }
    Write-Host 'React 管理台已运行。更换 API 地址时，请先停止现有 Vite。'
} else {
    Assert-PortFree 5173
    $vite = Join-Path $frontend 'node_modules/vite/bin/vite.js'
    if (-not (Test-Path $vite)) {
        Push-Location $frontend
        try {
            npm ci
            if ($LASTEXITCODE -ne 0) { throw '前端依赖安装失败。' }
        } finally { Pop-Location }
    }
    $node = (Get-Command node -ErrorAction Stop).Source
    $ui = Start-ServiceProcess 'admin-ui' $node @('node_modules/vite/bin/vite.js') $frontend
    Wait-Service $uiUrl $ui 'admin-ui'
}
Write-Host "管理台 $uiUrl"
