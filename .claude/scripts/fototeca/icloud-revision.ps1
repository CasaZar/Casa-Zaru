param(
  [Parameter(Mandatory)][string]$Clasif,       # carpeta con clasificacion.jsonl (ej. ...\icloud\clasif-1)
  [string]$Base = "$env:LOCALAPPDATA\CasaZaru\fototeca\icloud",
  [string]$Out
)
# Página LOCAL de revisión (nunca se publica: trae fotos personales y datos de clientes).
# Muestra las útiles (zaru=sí, uso<>descartar, calidad>=2) y las dudosas con algún uso.
# Cada foto se marca Entra / No entra; el botón «Copiar decisiones» deja la lista en el portapapeles.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Web.Extensions
$ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer; $ser.MaxJsonLength = [int]::MaxValue
if (-not $Out) { $Out = Join-Path $Clasif 'revision.html' }
# id -> carpeta de miniaturas (el id lleva la tanda: I202610a-0001 -> 2026-10a)
function Mini($id) {
  $t = $id.Substring(1, $id.IndexOf('-') - 1); $t = $t.Substring(0,4) + '-' + $t.Substring(4)
  $m = Join-Path $Base "$t\mini"
  $f = Join-Path $m "$id.jpg"; if (Test-Path $f) { return $f }
  $v = Get-ChildItem $m -Filter "$($id)_*.jpg" | Sort-Object Name | Select-Object -First 1
  if ($v) { return $v.FullName }; $null
}
$rows = Get-Content (Join-Path $Clasif 'clasificacion.jsonl') -Encoding UTF8 | % { $ser.DeserializeObject($_) } | ? { $_['zaru'] }
$util = @($rows | ? { $_['zaru'] -eq 'sí' -and $_['uso'] -ne 'descartar' -and [int]$_['calidad'] -ge 2 })
$duda = @($rows | ? { $_['zaru'] -eq 'duda' -and $_['uso'] -ne 'descartar' })
function Tarjetas($lista, $def) {
  $sb = New-Object Text.StringBuilder
  foreach ($r in ($lista | Sort-Object { -[int]$_['calidad'] })) {
    $p = Mini $r['id']; if (-not $p) { continue }
    $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($p))
    $txt = [System.Web.HttpUtility]::HtmlEncode("$($r['producto']) · $($r['madera']) · calidad $($r['calidad']) · $($r['uso'])")
    $des = [System.Web.HttpUtility]::HtmlEncode([string]$r['descripcion'])
    [void]$sb.Append("<div class='c $def' data-id='$($r['id'])'><img src='data:image/jpeg;base64,$b64'><div class='t'><b>$($r['id'])</b><br>$txt<br><span>$des</span></div><div class='b'><button class='si'>Entra</button><button class='no'>No entra</button></div></div>")
  }
  $sb.ToString()
}
$html = @"
<!DOCTYPE html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Revisión iCloud</title><style>
body{font-family:Poppins,system-ui,sans-serif;background:#f6f4ef;color:#2b2b2b;margin:0;padding:16px}
h1{font-size:20px;color:#485B3D;margin:0 0 4px} h2{font-size:16px;color:#485B3D;margin:24px 0 4px} p{margin:0 0 10px;font-size:13px}
.g{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:12px}
.c{background:#fff;border:3px solid #ddd;border-radius:10px;overflow:hidden;display:flex;flex-direction:column}
.c img{width:100%;height:200px;object-fit:cover;cursor:zoom-in}
.c.si{border-color:#485B3D} .c.no{border-color:#B5652E;opacity:.55}
.t{font-size:12px;padding:6px 8px;flex:1} .t span{color:#666}
.b{display:flex} .b button{flex:1;border:0;padding:8px;font-size:13px;cursor:pointer;background:#eee}
.c.si .si{background:#485B3D;color:#fff} .c.no .no{background:#B5652E;color:#fff}
#bar{position:sticky;top:0;background:#f6f4ef;padding:8px 0;z-index:2;display:flex;gap:10px;align-items:center;flex-wrap:wrap}
#bar button{background:#485B3D;color:#fff;border:0;border-radius:8px;padding:10px 14px;font-size:14px;cursor:pointer}
#cuenta{font-size:13px} #z{position:fixed;inset:0;background:rgba(0,0,0,.85);display:none;align-items:center;justify-content:center;z-index:9}
#z img{max-width:95vw;max-height:95vh}
</style></head><body>
<h1>Revisión iCloud — tanda $(Split-Path $Clasif -Leaf)</h1>
<p>Verde = entra a la Fototeca. Terracota = no entra. Toca la foto para verla grande. Al terminar, «Copiar decisiones» y pégalas en el chat.</p>
<div id="bar"><button id="copiar">Copiar decisiones</button><span id="cuenta"></span></div>
<h2>En duda ($($duda.Count)) — decide tú</h2><p>Parten sin marcar.</p><div class="g">$(Tarjetas $duda '')</div>
<h2>Útiles ($($util.Count)) — entran salvo que digas lo contrario</h2><p>Parten en verde; marca «No entra» las que estén mal.</p><div class="g">$(Tarjetas $util 'si')</div>
<div id="z"><img></div>
<script>
const K='rev-$(Split-Path $Clasif -Leaf)';const est=JSON.parse(localStorage.getItem(K)||'{}');
const cs=[...document.querySelectorAll('.c')];
cs.forEach(c=>{const v=est[c.dataset.id];if(v){c.classList.remove('si','no');c.classList.add(v)}
 c.querySelector('.si').onclick=()=>marca(c,'si');c.querySelector('.no').onclick=()=>marca(c,'no');
 c.querySelector('img').onclick=e=>{const z=document.getElementById('z');z.querySelector('img').src=e.target.src;z.style.display='flex'}});
document.getElementById('z').onclick=e=>e.currentTarget.style.display='none';
function marca(c,v){c.classList.remove('si','no');c.classList.add(v);est[c.dataset.id]=v;localStorage.setItem(K,JSON.stringify(est));cuenta()}
function cuenta(){const si=cs.filter(c=>c.classList.contains('si')).length,no=cs.filter(c=>c.classList.contains('no')).length;
 document.getElementById('cuenta').textContent='Entran '+si+' · No entran '+no+' · Sin decidir '+(cs.length-si-no)}
document.getElementById('copiar').onclick=()=>{const si=cs.filter(c=>c.classList.contains('si')).map(c=>c.dataset.id),no=cs.filter(c=>c.classList.contains('no')).map(c=>c.dataset.id);
 const t='REVISION $(Split-Path $Clasif -Leaf)\nENTRAN: '+si.join(' ')+'\nNO: '+no.join(' ');navigator.clipboard.writeText(t).then(()=>alert('Copiado: pégalo en el chat'),()=>prompt('Copia esto:',t))};
cuenta();
</script></body></html>
"@
[IO.File]::WriteAllText($Out, $html, (New-Object Text.UTF8Encoding $false))
"útiles: $($util.Count)  dudosas con uso: $($duda.Count)  ->  $Out  ($([math]::Round((Get-Item $Out).Length/1MB,1)) MB)"
