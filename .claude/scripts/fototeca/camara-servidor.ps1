param([int]$Port = 5655, [string]$Root = "$env:LOCALAPPDATA\CasaZaru\fototeca\camara-nikon")
# Servidor LOCAL de la página para elegir (solo localhost, nunca se publica).
#  GET  /...        archivos de $Root (página y miniaturas)
#  GET  /orig/<id>  el original copiado en el Drive, por trozos (para ver los videos)
#  GET  /marcas     las marcas guardadas  (/ideas: igual, con las ideas de anuncio en ideas.json)
#  POST /marcas     guarda las marcas en marcas.json (antes deja la versión anterior en respaldo-marcas\)
$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path $Root).Path.TrimEnd('\')
$orig = @{}; Import-Csv "$Root\piezas.csv" | ForEach-Object { $orig[$_.id] = $_.copia }
$guarda = @{ '/marcas' = "$Root\marcas.json"; '/ideas' = "$Root\ideas.json" }; $resp = "$Root\respaldo-marcas"; [void][IO.Directory]::CreateDirectory($resp)
$mime = @{ '.html' = 'text/html; charset=utf-8'; '.js' = 'application/javascript; charset=utf-8'; '.json' = 'application/json; charset=utf-8'; '.jpg' = 'image/jpeg'; '.mov' = 'video/mp4'; '.mp4' = 'video/mp4'; '.svg' = 'image/svg+xml'; '.png' = 'image/png' }
$l = New-Object Net.HttpListener; $l.Prefixes.Add("http://localhost:$Port/"); $l.Start()
"Sirviendo $Root en http://localhost:$Port/"
function Texto($res, $cod, $t) { $b = [Text.Encoding]::UTF8.GetBytes($t); $res.StatusCode = $cod; $res.ContentType = 'application/json; charset=utf-8'; $res.ContentLength64 = $b.Length; $res.OutputStream.Write($b, 0, $b.Length) }
while ($l.IsListening) {
  $c = $l.GetContext(); $q = $c.Request; $r = $c.Response
  try {
    $p = [Uri]::UnescapeDataString($q.Url.AbsolutePath)
    if ($guarda[$p] -and $q.HttpMethod -eq 'POST') {
      $marcas = $guarda[$p]; $campo = $p.Substring(1)
      # el encabezado propio impide que otra página del navegador escriba aquí
      if ($q.Headers['X-Fototeca'] -ne '1') { Texto $r 403 '{"ok":false}'; continue }
      $t = (New-Object IO.StreamReader $q.InputStream, ([Text.Encoding]::UTF8)).ReadToEnd()
      $n = $t | ConvertFrom-Json
      if ($null -eq $n -or $n.PSObject.Properties.Name -notcontains $campo) { Texto $r 400 '{"ok":false}'; continue }
      if (Test-Path $marcas) { Copy-Item $marcas "$resp\$campo-$(Get-Date -f 'yyyyMMdd-HHmm').json" -Force }
      [IO.File]::WriteAllText("$marcas.tmp", $t, (New-Object Text.UTF8Encoding $false)); Move-Item "$marcas.tmp" $marcas -Force
      Texto $r 200 '{"ok":true}'
    }
    elseif ($guarda[$p]) { $marcas = $guarda[$p]; if (Test-Path $marcas) { Texto $r 200 ([IO.File]::ReadAllText($marcas, [Text.Encoding]::UTF8)) } else { Texto $r 200 $(if ($p -eq '/ideas') { '{"ideas":[]}' } else { '{"marcas":{}}' }) } }
    else {
      if ($p -like '/orig/*') { $f = $orig[$p.Substring(6)] }
      else { if ($p -eq '/') { $p = '/index.html' }; $f = [IO.Path]::GetFullPath((Join-Path $Root $p.TrimStart('/'))); if (-not $f.StartsWith("$Root\")) { $f = $null } }
      if (-not $f -or -not [IO.File]::Exists($f)) { Texto $r 404 '{"error":"no existe"}'; continue }
      $r.ContentType = $mime[[IO.Path]::GetExtension($f).ToLower()]
      $s = New-Object IO.FileStream $f, ([IO.FileMode]::Open), ([IO.FileAccess]::Read), ([IO.FileShare]::ReadWrite)
      try {
        $ini = [long]0; $fin = $s.Length - 1; $r.AddHeader('Accept-Ranges', 'bytes')
        if ($q.Headers['Range'] -match 'bytes=(\d*)-(\d*)') {
          if ($matches[1]) { $ini = [long]$matches[1]; if ($matches[2]) { $fin = [math]::Min($fin, [long]$matches[2]) } } else { $ini = [math]::Max(0, $s.Length - [long]$matches[2]) }
          $fin = [math]::Min($fin, $ini + 4MB - 1)   # de a 4 MB: no deja pegado al resto
          if ($ini -gt $fin) { $r.StatusCode = 416; continue }
          $r.StatusCode = 206; $r.AddHeader('Content-Range', "bytes $ini-$fin/$($s.Length)")
        }
        if ($p -match '^/[gm]/') { $r.AddHeader('Cache-Control', 'max-age=86400') } else { $r.AddHeader('Cache-Control', 'no-cache') }
        $n = [int]($fin - $ini + 1); $b = New-Object byte[] $n; $s.Position = $ini; $g = 0
        while ($g -lt $n) { $k = $s.Read($b, $g, $n - $g); if ($k -le 0) { break }; $g += $k }
        $r.ContentLength64 = $g; $r.OutputStream.Write($b, 0, $g)
      } finally { $s.Close() }
    }
  } catch { try { $r.StatusCode = 500 } catch {} }
  finally { try { $r.Close() } catch {} }
}
