param(
  [int]$Port = 8080
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$ResolvedRoot = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
$ResolvedRootPrefix = $ResolvedRoot + [System.IO.Path]::DirectorySeparatorChar
$DataDir = Join-Path $Root "data"
$DbPath = Join-Path $DataDir "db.json"
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$MaxHeaderBytes = 65536
$MaxBodyBytes = 5 * 1024 * 1024 # 5MB

if (-not (Test-Path $DataDir)) {
  New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
}

$MimeTypes = @{
  ".html" = "text/html; charset=utf-8"
  ".css"  = "text/css; charset=utf-8"
  ".js"   = "application/javascript; charset=utf-8"
  ".json" = "application/json; charset=utf-8"
  ".svg"  = "image/svg+xml"
  ".png"  = "image/png"
  ".ico"  = "image/x-icon"
}

try {
  $Listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, $Port)
  $Listener.Start()
} catch {
  $Listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $Port)
  $Listener.Start()
}

$LanIps = @()
try {
  $LanIps = [System.Net.Dns]::GetHostAddresses([System.Net.Dns]::GetHostName()) |
    Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork -and -not $_.IPAddressToString.StartsWith("127.") } |
    ForEach-Object { $_.IPAddressToString }
} catch {}

Write-Host "====================================================" -ForegroundColor Cyan
Write-Host " DDC GAS CONTROL v2 - Server dang chay!" -ForegroundColor Green
Write-Host " Portal:      http://localhost:$Port/" -ForegroundColor White
Write-Host " App De Nghi: http://localhost:$Port/de-nghi/" -ForegroundColor Yellow
Write-Host " App Quan Ly: http://localhost:$Port/quan-ly/" -ForegroundColor Yellow
foreach ($ip in $LanIps) {
  Write-Host " Wi-Fi LAN (Dien thoai): http://${ip}:$Port/de-nghi/" -ForegroundColor Cyan
}
Write-Host "====================================================" -ForegroundColor Cyan
Write-Host "Nhan Ctrl+C de dung server."

function Write-HttpResponse($Stream, [int]$StatusCode, [string]$StatusText, [string]$ContentType, [byte[]]$BodyBytes, [hashtable]$ExtraHeaders = $null) {
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append("HTTP/1.1 $StatusCode $StatusText`r`n")
  if (-not [string]::IsNullOrEmpty($ContentType)) {
    [void]$sb.Append("Content-Type: $ContentType`r`n")
  }
  [void]$sb.Append("Content-Length: $($BodyBytes.Length)`r`n")
  [void]$sb.Append("Cache-Control: no-store`r`n")
  if ($null -ne $ExtraHeaders) {
    foreach ($k in $ExtraHeaders.Keys) {
      [void]$sb.Append("${k}: $($ExtraHeaders[$k])`r`n")
    }
  }
  [void]$sb.Append("Connection: close`r`n`r`n")
  $HeaderBytes = [System.Text.Encoding]::ASCII.GetBytes($sb.ToString())
  $Stream.Write($HeaderBytes, 0, $HeaderBytes.Length)
  if ($BodyBytes.Length -gt 0) {
    $Stream.Write($BodyBytes, 0, $BodyBytes.Length)
  }
  $Stream.Flush()
}

function Send-Json($Stream, [int]$StatusCode, [string]$StatusText, $Object, [hashtable]$ExtraHeaders = $null) {
  $Json = $Object | ConvertTo-Json -Depth 12 -Compress
  $Bytes = $Utf8NoBom.GetBytes($Json)
  Write-HttpResponse $Stream $StatusCode $StatusText "application/json; charset=utf-8" $Bytes $ExtraHeaders
}

function Get-ApiCorsHeaders([hashtable]$ReqHeaders, [string]$AllowedMethods) {
  $Headers = @{
    "Allow"                        = $AllowedMethods
    "Access-Control-Allow-Methods" = $AllowedMethods
    "Access-Control-Allow-Headers" = "Content-Type, Authorization, X-Expected-Revision"
  }
  if ($ReqHeaders.ContainsKey("origin")) {
    $Origin = $ReqHeaders["origin"]
    $Uri = $null
    if ([System.Uri]::TryCreate($Origin, [System.UriKind]::Absolute, [ref]$Uri)) {
      $HostLower = $Uri.Host.ToLower()
      $IsAllowed = ($HostLower -eq "localhost" -or $HostLower -eq "127.0.0.1" -or ($LanIps -contains $HostLower))
      if ($IsAllowed) {
        $Headers["Access-Control-Allow-Origin"] = $Origin
        $Headers["Vary"] = "Origin"
      }
    }
  }
  return $Headers
}

function Test-IsBlockedIpAddress([System.Net.IPAddress]$Ip) {
  if ($null -eq $Ip) { return $true }
  if ($Ip.IsIPv4MappedToIPv6) {
    $Ip = $Ip.MapToIPv4()
  }
  if ($Ip.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
    $b = $Ip.GetAddressBytes()
    if ($b[0] -eq 0) { return $true }                                   # 0.0.0.0/8
    if ($b[0] -eq 10) { return $true }                                  # 10.0.0.0/8
    if ($b[0] -eq 127) { return $true }                                 # 127.0.0.0/8 loopback
    if ($b[0] -eq 169 -and $b[1] -eq 254) { return $true }              # 169.254.0.0/16 link-local / cloud metadata
    if ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) { return $true } # 172.16.0.0/12
    if ($b[0] -eq 192 -and $b[1] -eq 168) { return $true }              # 192.168.0.0/16
    if ($b[0] -eq 100 -and $b[1] -ge 64 -and $b[1] -le 127) { return $true } # 100.64.0.0/10 CGNAT
    if ($b[0] -ge 224) { return $true }                                 # multicast / reserved
    return $false
  }
  if ($Ip.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6) {
    if ([System.Net.IPAddress]::IsLoopback($Ip)) { return $true }
    if ($Ip.Equals([System.Net.IPAddress]::IPv6None) -or $Ip.Equals([System.Net.IPAddress]::IPv6Any)) { return $true }
    $b = $Ip.GetAddressBytes()
    if (($b[0] -band 0xFE) -eq 0xFC) { return $true }                   # fc00::/7 ULA
    if ($b[0] -eq 0xFE -and ($b[1] -band 0xC0) -eq 0x80) { return $true } # fe80::/10 link-local
    return $false
  }
  return $true
}

function Test-SafeWebhookUrl([string]$Url) {
  if ([string]::IsNullOrWhiteSpace($Url)) {
    return @{ ok = $false; error = "Chua cau hinh Webhook URL cho Bot Zalo." }
  }
  $Uri = $null
  if (-not [System.Uri]::TryCreate($Url, [System.UriKind]::Absolute, [ref]$Uri)) {
    return @{ ok = $false; error = "Webhook URL khong dung dinh dang." }
  }
  if ($Uri.Scheme -ne "http" -and $Uri.Scheme -ne "https") {
    return @{ ok = $false; error = "Webhook URL phai su dung giao thuc http:// hoac https://." }
  }
  $HostName = $Uri.Host.ToLower().Trim('[', ']')
  if ([string]::IsNullOrWhiteSpace($HostName) -or
      $HostName -eq "localhost" -or
      $HostName.EndsWith(".localhost") -or
      $HostName.EndsWith(".local") -or
      $HostName.EndsWith(".internal") -or
      $HostName -eq "metadata.google.internal" -or
      $HostName -eq "metadata") {
    return @{ ok = $false; error = "Webhook URL khong duoc tro toi dia chi noi bo hoac localhost (SSRF)." }
  }

  $ParsedIp = $null
  if ([System.Net.IPAddress]::TryParse($HostName, [ref]$ParsedIp)) {
    if (Test-IsBlockedIpAddress $ParsedIp) {
      return @{ ok = $false; error = "Webhook URL khong duoc tro toi dia chi IP noi bo hoac metadata (SSRF)." }
    }
    return @{ ok = $true }
  }

  try {
    $ResolvedIps = [System.Net.Dns]::GetHostAddresses($HostName)
    foreach ($rip in $ResolvedIps) {
      if (Test-IsBlockedIpAddress $rip) {
        return @{ ok = $false; error = "Webhook URL phan giai toi dia chi IP noi bo bi chan (SSRF)." }
      }
    }
  } catch {
    # Allow Invoke-WebRequest to report DNS error as 502
  }
  return @{ ok = $true }
}

function Decode-ChunkedBody([byte[]]$RawBytes, [int]$Offset, [int]$Length, [int]$MaxBytes) {
  $Out = New-Object System.IO.MemoryStream
  try {
    $Pos = $Offset
    $End = $Offset + $Length
    while ($Pos -lt $End) {
      $LineEnd = -1
      for ($i = $Pos; $i -lt ($End - 1); $i++) {
        if ($RawBytes[$i] -eq 13 -and $RawBytes[$i + 1] -eq 10) {
          $LineEnd = $i
          break
        }
      }
      if ($LineEnd -lt 0) { break }
      $SizeStr = [System.Text.Encoding]::ASCII.GetString($RawBytes, $Pos, $LineEnd - $Pos)
      $SemiIdx = $SizeStr.IndexOf(';')
      if ($SemiIdx -ge 0) { $SizeStr = $SizeStr.Substring(0, $SemiIdx) }
      $ChunkSize = [Convert]::ToInt32($SizeStr.Trim(), 16)
      $Pos = $LineEnd + 2
      if ($ChunkSize -eq 0) { break }
      if (($Out.Length + $ChunkSize) -gt $MaxBytes) {
        return @{ tooLarge = $true; bytes = $null }
      }
      if (($Pos + $ChunkSize) -gt $End) { break }
      $Out.Write($RawBytes, $Pos, $ChunkSize)
      $Pos += $ChunkSize + 2
    }
    return @{ tooLarge = $false; bytes = $Out.ToArray() }
  } finally {
    $Out.Dispose()
  }
}

function Write-DbAtomic([string]$TargetPath, [string]$Content) {
  $TmpPath = "$TargetPath.tmp.$([System.Guid]::NewGuid().ToString('N'))"
  try {
    [System.IO.File]::WriteAllText($TmpPath, $Content, $Utf8NoBom)
    if (Test-Path $TargetPath) {
      try {
        [System.IO.File]::Replace($TmpPath, $TargetPath, $null)
      } catch {
        Move-Item -Path $TmpPath -Destination $TargetPath -Force
      }
    } else {
      [System.IO.File]::Move($TmpPath, $TargetPath)
    }
  } catch {
    if (Test-Path $TmpPath) {
      try { Remove-Item -Path $TmpPath -Force } catch {}
    }
    throw
  }
}

function Test-IsAllowedStaticPath([string]$RelPathNormalized) {
  # Only allow public web assets: index.html, de-nghi/*, quan-ly/*, shared/*
  $Lower = $RelPathNormalized.ToLower()
  if ($Lower -eq "index.html") { return $true }
  if ($Lower -eq "de-nghi" -or $Lower.StartsWith("de-nghi/")) { return $true }
  if ($Lower -eq "quan-ly" -or $Lower.StartsWith("quan-ly/")) { return $true }
  if ($Lower.StartsWith("shared/")) { return $true }
  return $false
}

function Test-IsSensitivePath([string]$RelPathNormalized) {
  $Lower = $RelPathNormalized.ToLower()
  if ($Lower -eq "server.ps1" -or $Lower -eq "chayungdung.bat" -or $Lower -eq "package.json" -or $Lower -eq "vercel.json") { return $true }
  if ($Lower -eq "api" -or $Lower.StartsWith("api/")) { return $true }
  if ($Lower -eq "data" -or $Lower.StartsWith("data/")) { return $true }
  if ($Lower -eq "logs" -or $Lower.StartsWith("logs/")) { return $true }
  if ($Lower.StartsWith(".")) { return $true }
  return $false
}

try {
  while ($true) {
    $Client = $Listener.AcceptTcpClient()
    $Mem = New-Object System.IO.MemoryStream
    try {
      $Client.ReceiveTimeout = 5000
      $Client.SendTimeout = 5000
      $Stream = $Client.GetStream()

      $Buffer = New-Object byte[] 8192
      $HeaderEnd = -1
      $ContentLength = 0
      $IsChunked = $false
      $PayloadTooLarge = $false
      $HeaderTooLarge = $false

      while ($true) {
        $Read = $Stream.Read($Buffer, 0, $Buffer.Length)
        if ($Read -le 0) { break }
        $Mem.Write($Buffer, 0, $Read)

        if ($HeaderEnd -lt 0) {
          if ($Mem.Length -gt $MaxHeaderBytes) {
            $HeaderTooLarge = $true
            break
          }
          # O(1) buffer view without copying entire stream
          $BufView = $Mem.GetBuffer()
          $TextSoFar = [System.Text.Encoding]::ASCII.GetString($BufView, 0, [int]$Mem.Length)
          $Idx = $TextSoFar.IndexOf("`r`n`r`n")
          if ($Idx -ge 0) {
            $HeaderEnd = $Idx + 4
            $HeaderPart = $TextSoFar.Substring(0, $Idx)
            if ($HeaderPart -match "(?im)^Content-Length:\s*(\d+)") {
              $ParsedLen = [long]$Matches[1]
              if ($ParsedLen -gt $MaxBodyBytes) {
                $PayloadTooLarge = $true
                break
              }
              $ContentLength = [int]$ParsedLen
            }
            if ($HeaderPart -match "(?im)^Transfer-Encoding:\s*.*chunked") {
              $IsChunked = $true
            }
          }
        }

        if ($HeaderEnd -ge 0) {
          if ($IsChunked) {
            if (($Mem.Length - $HeaderEnd) -gt ($MaxBodyBytes + 65536)) {
              $PayloadTooLarge = $true
              break
            }
            $BufView = $Mem.GetBuffer()
            $BodyTailLen = [int]($Mem.Length - $HeaderEnd)
            $TailCheckStart = [Math]::Max($HeaderEnd, [int]$Mem.Length - 16)
            $TailStr = [System.Text.Encoding]::ASCII.GetString($BufView, $TailCheckStart, [int]$Mem.Length - $TailCheckStart)
            if ($TailStr.Contains("0`r`n`r`n")) { break }
          } elseif ($Mem.Length -ge ($HeaderEnd + $ContentLength)) {
            break
          }
        }
      }

      if ($HeaderTooLarge) {
        Send-Json $Stream 431 "Request Header Fields Too Large" @{ ok = $false; error = "Request headers too large." }
        continue
      }
      if ($PayloadTooLarge) {
        Send-Json $Stream 413 "Payload Too Large" @{ ok = $false; error = "Payload exceeds 5MB limit." }
        continue
      }

      $TotalLen = [int]$Mem.Length
      if ($TotalLen -eq 0 -or $HeaderEnd -lt 0) {
        continue
      }

      $BufBytes = $Mem.GetBuffer()
      $HeaderStr = [System.Text.Encoding]::ASCII.GetString($BufBytes, 0, $HeaderEnd - 4)
      $Lines = $HeaderStr -split "`r`n"
      $ReqLine = $Lines[0] -split " "
      $Method = $ReqLine[0].ToUpper()
      $RawUrl = if ($ReqLine.Length -ge 2) { $ReqLine[1] } else { "/" }
      $Path = ($RawUrl -split "\?")[0]

      $ReqHeaders = @{}
      for ($i = 1; $i -lt $Lines.Length; $i++) {
        $ColonIdx = $Lines[$i].IndexOf(':')
        if ($ColonIdx -gt 0) {
          $hName = $Lines[$i].Substring(0, $ColonIdx).Trim().ToLower()
          $hVal = $Lines[$i].Substring($ColonIdx + 1).Trim()
          $ReqHeaders[$hName] = $hVal
        }
      }

      $BodyStr = ""
      if ($IsChunked) {
        $Decoded = Decode-ChunkedBody $BufBytes $HeaderEnd ($TotalLen - $HeaderEnd) $MaxBodyBytes
        if ($Decoded.tooLarge) {
          Send-Json $Stream 413 "Payload Too Large" @{ ok = $false; error = "Payload exceeds 5MB limit." }
          continue
        }
        if ($null -ne $Decoded.bytes -and $Decoded.bytes.Length -gt 0) {
          $BodyStr = [System.Text.Encoding]::UTF8.GetString($Decoded.bytes)
        }
      } elseif ($ContentLength -gt 0 -and $TotalLen -ge ($HeaderEnd + $ContentLength)) {
        $BodyStr = [System.Text.Encoding]::UTF8.GetString($BufBytes, $HeaderEnd, $ContentLength)
      }

      # ================= API: /api/store =================
      if ($Path -eq "/api/store") {
        $CorsHeaders = Get-ApiCorsHeaders $ReqHeaders "GET, POST, OPTIONS"
        if ($Method -eq "OPTIONS") {
          Write-HttpResponse $Stream 204 "No Content" "" ([byte[]]@()) $CorsHeaders
          continue
        }
        if ($Method -eq "GET") {
          if (Test-Path $DbPath) {
            $Raw = [System.IO.File]::ReadAllText($DbPath, $Utf8NoBom)
            $Bytes = $Utf8NoBom.GetBytes($Raw)
            Write-HttpResponse $Stream 200 "OK" "application/json; charset=utf-8" $Bytes $CorsHeaders
          } else {
            Send-Json $Stream 200 "OK" @{} $CorsHeaders
          }
          continue
        }
        if ($Method -eq "POST") {
          if ([string]::IsNullOrWhiteSpace($BodyStr)) {
            Send-Json $Stream 400 "Bad Request" @{ ok = $false; error = "Request body cannot be empty." } $CorsHeaders
            continue
          }

          $Parsed = $null
          try {
            $Parsed = $BodyStr | ConvertFrom-Json
          } catch {
            Send-Json $Stream 400 "Bad Request" @{ ok = $false; error = "Invalid JSON payload." } $CorsHeaders
            continue
          }

          if ($null -eq $Parsed -or $Parsed -is [System.Array] -or $Parsed -is [string] -or $Parsed -is [ValueType]) {
            Send-Json $Stream 400 "Bad Request" @{ ok = $false; error = "Payload must be a JSON object." } $CorsHeaders
            continue
          }

          $HasGases = ($null -ne $Parsed.PSObject.Properties["gases"]) -and ($Parsed.gases -is [System.Collections.IList])
          $HasRequests = ($null -ne $Parsed.PSObject.Properties["requests"]) -and ($Parsed.requests -is [System.Collections.IList])
          $HasTransactions = ($null -ne $Parsed.PSObject.Properties["transactions"]) -and ($Parsed.transactions -is [System.Collections.IList])

          if (-not ($HasGases -and $HasRequests -and $HasTransactions)) {
            Send-Json $Stream 400 "Bad Request" @{ ok = $false; error = "Payload must contain gases, requests, and transactions arrays." } $CorsHeaders
            continue
          }

          # Optimistic concurrency check via X-Expected-Revision header
          $CurrentRev = 0
          $CurrentDbObj = $null
          if (Test-Path $DbPath) {
            try {
              $CurrentRaw = [System.IO.File]::ReadAllText($DbPath, $Utf8NoBom)
              $CurrentDbObj = $CurrentRaw | ConvertFrom-Json
              if ($null -ne $CurrentDbObj -and $null -ne $CurrentDbObj.PSObject.Properties["revision"]) {
                $CurrentRev = [int]$CurrentDbObj.revision
              } else {
                $CurrentRev = 1
              }
            } catch {
              $CurrentRev = 0
            }
          }

          if ($ReqHeaders.ContainsKey("x-expected-revision")) {
            $ExpectedRev = 0
            if (-not [int]::TryParse($ReqHeaders["x-expected-revision"], [ref]$ExpectedRev)) {
              Send-Json $Stream 400 "Bad Request" @{ ok = $false; error = "Invalid X-Expected-Revision header." } $CorsHeaders
              continue
            }
            if ((Test-Path $DbPath) -and $ExpectedRev -ne $CurrentRev) {
              Send-Json $Stream 409 "Conflict" @{
                ok              = $false
                conflict        = $true
                error           = "Data was modified by another user."
                currentRevision = $CurrentRev
                serverState     = $CurrentDbObj
              } $CorsHeaders
              continue
            }
          }

          Write-DbAtomic $DbPath $BodyStr
          $SavedRev = if ($null -ne $Parsed.PSObject.Properties["revision"]) { [int]$Parsed.revision } else { $CurrentRev + 1 }
          Send-Json $Stream 200 "OK" @{ ok = $true; revision = $SavedRev } $CorsHeaders
          continue
        }

        Send-Json $Stream 405 "Method Not Allowed" @{ ok = $false; error = "Method not allowed" } $CorsHeaders
        continue
      }

      # ================= API: /api/zalo-notify =================
      if ($Path -eq "/api/zalo-notify") {
        $CorsHeaders = Get-ApiCorsHeaders $ReqHeaders "POST, OPTIONS"
        if ($Method -eq "OPTIONS") {
          Write-HttpResponse $Stream 204 "No Content" "" ([byte[]]@()) $CorsHeaders
          continue
        }
        if ($Method -ne "POST") {
          Send-Json $Stream 405 "Method Not Allowed" @{ ok = $false; error = "Method not allowed" } $CorsHeaders
          continue
        }

        if ([string]::IsNullOrWhiteSpace($BodyStr)) {
          Send-Json $Stream 400 "Bad Request" @{ ok = $false; error = "Request body cannot be empty." } $CorsHeaders
          continue
        }

        $Payload = $null
        try {
          $Payload = $BodyStr | ConvertFrom-Json
        } catch {
          Send-Json $Stream 400 "Bad Request" @{ ok = $false; error = "Invalid JSON payload." } $CorsHeaders
          continue
        }

        if ($null -eq $Payload -or $Payload -is [System.Array] -or $Payload -is [string] -or $Payload -is [ValueType]) {
          Send-Json $Stream 400 "Bad Request" @{ ok = $false; error = "Payload must be a JSON object." } $CorsHeaders
          continue
        }

        if ([string]::IsNullOrWhiteSpace($Payload.message)) {
          Send-Json $Stream 400 "Bad Request" @{ ok = $false; error = "Thieu noi dung tin nhan (message)." } $CorsHeaders
          continue
        }

        $Mode = if ($null -ne $Payload.PSObject.Properties["mode"] -and -not [string]::IsNullOrWhiteSpace($Payload.mode)) {
          [string]$Payload.mode
        } else {
          "webhook"
        }

        if ($Mode -eq "simulate") {
          Send-Json $Stream 200 "OK" @{ ok = $true; detail = "Che do mo phong." } $CorsHeaders
          continue
        } elseif ($Mode -eq "webhook") {
          $UrlCheck = Test-SafeWebhookUrl ([string]$Payload.webhookUrl)
          if (-not $UrlCheck.ok) {
            Send-Json $Stream 400 "Bad Request" @{ ok = $false; error = $UrlCheck.error } $CorsHeaders
            continue
          }

          $Headers = @{ "Content-Type" = "application/json; charset=utf-8" }
          if ($Payload.webhookToken) {
            $Headers["Authorization"] = "Bearer $($Payload.webhookToken)"
          }
          $ForwardBody = @{
            event     = "gas_request_approved"
            groupName = $Payload.groupName
            message   = $Payload.message
            text      = $Payload.message
            data      = $Payload.data
          } | ConvertTo-Json -Depth 8
          $BytesOut = $Utf8NoBom.GetBytes($ForwardBody)
          try {
            $Resp = Invoke-WebRequest -Uri $Payload.webhookUrl -Method Post -Headers $Headers -Body $BytesOut -TimeoutSec 10 -UseBasicParsing
            Send-Json $Stream 200 "OK" @{ ok = $true; detail = "Da gui thanh cong qua Webhook (HTTP $($Resp.StatusCode))." } $CorsHeaders
          } catch {
            Send-Json $Stream 502 "Bad Gateway" @{ ok = $false; error = "Loi gui Webhook: $($_.Exception.Message)" } $CorsHeaders
          }
          continue
        } elseif ($Mode -eq "zalo_oa") {
          if (-not $Payload.oaAccessToken -or -not $Payload.oaGroupId) {
            Send-Json $Stream 400 "Bad Request" @{ ok = $false; error = "Chua nhap du OA Access Token va Group ID." } $CorsHeaders
            continue
          }

          $Headers = @{
            "Content-Type" = "application/json; charset=utf-8"
            "access_token" = $Payload.oaAccessToken
          }
          $OaBody = @{
            recipient = @{ group_id = $Payload.oaGroupId }
            message   = @{ text = $Payload.message }
          } | ConvertTo-Json -Depth 6
          $BytesOut = $Utf8NoBom.GetBytes($OaBody)
          try {
            $Resp = Invoke-WebRequest -Uri "https://openapi.zalo.me/v3.0/oa/group/message" -Method Post -Headers $Headers -Body $BytesOut -TimeoutSec 10 -UseBasicParsing
            $OaJson = $null
            try { $OaJson = $Resp.Content | ConvertFrom-Json } catch {}
            if ($null -ne $OaJson -and $null -ne $OaJson.PSObject.Properties["error"] -and [int]$OaJson.error -ne 0) {
              $OaMsg = if ($OaJson.message) { $OaJson.message } else { "Unknown error" }
              Send-Json $Stream 502 "Bad Gateway" @{ ok = $false; error = "Zalo OA API loi ($($OaJson.error)): $OaMsg" } $CorsHeaders
            } else {
              Send-Json $Stream 200 "OK" @{ ok = $true; detail = "Da gui qua Zalo OA Group API (HTTP $($Resp.StatusCode))." } $CorsHeaders
            }
          } catch {
            Send-Json $Stream 502 "Bad Gateway" @{ ok = $false; error = "Loi Zalo OA API: $($_.Exception.Message)" } $CorsHeaders
          }
          continue
        } else {
          Send-Json $Stream 400 "Bad Request" @{ ok = $false; error = "Che do khong ho tro: $Mode" } $CorsHeaders
          continue
        }
      }

      # Any unknown /api/* route must never fall through to static files
      if ($Path -eq "/api" -or $Path.StartsWith("/api/")) {
        Send-Json $Stream 404 "Not Found" @{ ok = $false; error = "API endpoint not found." }
        continue
      }

      # ================= STATIC FILES (ALLOWLIST + TRAVERSAL GUARD) =================
      if ($Method -ne "GET" -and $Method -ne "HEAD") {
        $MethodNotAllowed = $Utf8NoBom.GetBytes("405 Method Not Allowed")
        Write-HttpResponse $Stream 405 "Method Not Allowed" "text/plain; charset=utf-8" $MethodNotAllowed @{ "Allow" = "GET, HEAD" }
        continue
      }

      # Block raw or URL-encoded traversal sequences before unescaping
      if ($Path -match "(?i)(%2e|%2f|%5c|%00|\.\.|\\)") {
        $Forbidden = $Utf8NoBom.GetBytes("403 Forbidden")
        Write-HttpResponse $Stream 403 "Forbidden" "text/plain; charset=utf-8" $Forbidden
        continue
      }

      $RelPath = [System.Uri]::UnescapeDataString($Path.TrimStart("/"))
      # Double-check after unescaping
      if ($RelPath -match "(\.\.|\\|\x00)") {
        $Forbidden = $Utf8NoBom.GetBytes("403 Forbidden")
        Write-HttpResponse $Stream 403 "Forbidden" "text/plain; charset=utf-8" $Forbidden
        continue
      }

      if ([string]::IsNullOrEmpty($RelPath)) { $RelPath = "index.html" }
      $RelPathNormalized = $RelPath.TrimEnd("/")
      if ([string]::IsNullOrEmpty($RelPathNormalized)) { $RelPathNormalized = "index.html" }

      # Block sensitive server/config/data/log files explicitly
      if (Test-IsSensitivePath $RelPathNormalized) {
        $Forbidden = $Utf8NoBom.GetBytes("403 Forbidden")
        Write-HttpResponse $Stream 403 "Forbidden" "text/plain; charset=utf-8" $Forbidden
        continue
      }

      # Allow only public web files (index.html, de-nghi/*, quan-ly/*, shared/*)
      if (-not (Test-IsAllowedStaticPath $RelPathNormalized)) {
        $CandidatePath = Join-Path $Root ($RelPathNormalized -replace "/", "\")
        if (Test-Path $CandidatePath) {
          $Forbidden = $Utf8NoBom.GetBytes("403 Forbidden")
          Write-HttpResponse $Stream 403 "Forbidden" "text/plain; charset=utf-8" $Forbidden
        } else {
          $NotFound = $Utf8NoBom.GetBytes("404 Not Found")
          Write-HttpResponse $Stream 404 "Not Found" "text/plain; charset=utf-8" $NotFound
        }
        continue
      }

      $FullPath = Join-Path $Root ($RelPathNormalized -replace "/", "\")
      if (Test-Path $FullPath -PathType Container) {
        $FullPath = Join-Path $FullPath "index.html"
      } elseif (-not (Test-Path $FullPath) -and (Test-Path "$FullPath.html")) {
        $FullPath = "$FullPath.html"
      }

      # Canonical FullName containment check inside $Root
      $ResolvedFull = [System.IO.Path]::GetFullPath($FullPath)
      if (-not $ResolvedFull.StartsWith($ResolvedRootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        $Forbidden = $Utf8NoBom.GetBytes("403 Forbidden")
        Write-HttpResponse $Stream 403 "Forbidden" "text/plain; charset=utf-8" $Forbidden
        continue
      }

      if (Test-Path $ResolvedFull -PathType Leaf) {
        $Ext = [System.IO.Path]::GetExtension($ResolvedFull).ToLower()
        $ContentType = if ($MimeTypes.ContainsKey($Ext)) { $MimeTypes[$Ext] } else { "application/octet-stream" }
        $FileBytes = if ($Method -eq "HEAD") { [byte[]]@() } else { [System.IO.File]::ReadAllBytes($ResolvedFull) }
        Write-HttpResponse $Stream 200 "OK" $ContentType $FileBytes
      } else {
        $NotFound = $Utf8NoBom.GetBytes("404 Not Found")
        Write-HttpResponse $Stream 404 "Not Found" "text/plain; charset=utf-8" $NotFound
      }
    } catch {
      try {
        Send-Json $Stream 500 "Internal Server Error" @{ ok = $false; error = $_.Exception.Message }
      } catch {}
    } finally {
      $Mem.Dispose()
      $Client.Close()
    }
  }
} finally {
  $Listener.Stop()
}
