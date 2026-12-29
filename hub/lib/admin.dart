import 'dart:convert';
import 'dart:io';

import 'package:qr/qr.dart';
import 'package:rn_sync/rn_sync.dart';

import 'hub_app.dart';

/// 连接码二维码（SVG，管理页上显示，手机直接扫）。
String qrSvg(String data, {int scale = 4}) {
  final qr = QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.low);
  final img = QrImage(qr);
  final n = qr.moduleCount;
  const quiet = 3;
  final size = (n + quiet * 2) * scale;
  final b = StringBuffer(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $size $size" width="$size" height="$size">'
    '<rect width="100%" height="100%" fill="#fff"/><path fill="#000" d="',
  );
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      if (img.isDark(y, x)) b.write('M${(x + quiet) * scale} ${(y + quiet) * scale}h${scale}v${scale}h-${scale}z');
    }
  }
  b.write('"/></svg>');
  return b.toString();
}

/// 管理页的访问规则：本机直接进；经 Tailscale、局域网来的要带 Hub 令牌。
/// 另外防跨站：接口必须带 X-RN-Admin 头；本机访问时 Host 只能是 127.0.0.1 / localhost / [::1]（防 DNS 重绑定）。
String? adminDenied(HttpRequest req, String token, {required bool api}) {
  final remote = req.connectionInfo?.remoteAddress;
  final loopback = remote == null || HubServer.isLoopback(remote);
  final host = (req.headers.host ?? '').toLowerCase();
  final origin = req.headers.value('origin');
  if (loopback) {
    const ok = {'127.0.0.1', 'localhost', '::1', '[::1]'};
    if (!ok.contains(host)) return '请用 http://127.0.0.1 打开管理页';
  }
  if (origin != null && origin.isNotEmpty) {
    final o = Uri.tryParse(origin);
    if (o == null || o.authority.toLowerCase() != (req.headers.value('host') ?? '').toLowerCase()) return '不允许从别的网页调用';
  }
  if (api && req.headers.value('x-rn-admin') != '1') return '缺少管理请求头';
  if (!loopback && api && req.headers.value('authorization') != 'Bearer $token') return 'token';
  return null;
}

/// 管理页：/admin（网页）和 /admin/api/*（JSON）。
class HubAdmin {
  HubAdmin(this.app);

  final HubApp app;

  Future<bool> handle(HttpRequest req) async {
    final path = req.uri.path;
    if (path == '/' || path == '/admin' || path == '/admin/') {
      final denied = adminDenied(req, app.config.token, api: false);
      if (denied != null) {
        await _text(req.response, 403, denied);
        return true;
      }
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.html
        ..headers.set('Cache-Control', 'no-store')
        ..headers.set('X-Frame-Options', 'DENY')
        ..write(adminHtml);
      await req.response.close();
      return true;
    }
    if (!path.startsWith('/admin/api/')) return false;
    final denied = adminDenied(req, app.config.token, api: true);
    if (denied != null) {
      await HubServer.json(req.response, denied == 'token' ? 401 : 403, {
        'error': denied == 'token' ? '需要 Hub 令牌' : denied,
      });
      return true;
    }
    final name = path.substring('/admin/api/'.length);
    Map<String, dynamic> body = {};
    if (req.method == 'POST') {
      final text = await utf8.decodeStream(req);
      if (text.trim().isNotEmpty) body = (jsonDecode(text) as Map).cast<String, dynamic>();
    }
    try {
      switch ((req.method, name)) {
        case ('GET', 'status'):
          await HubServer.json(req.response, 200, await app.status());
        case ('POST', 'settings'):
          final r = await app.applySettings(body);
          await HubServer.json(req.response, 200, r);
        case ('POST', 'token'):
          app.resetToken();
          await HubServer.json(req.response, 200, {'ok': true});
        case ('POST', 'mirror'):
          final rep = await app.mirrorOnce(force: true, blobs: true);
          await HubServer.json(req.response, 200, {'ok': rep != null, 'text': app.lastMirrorText});
        case ('POST', 'oss_test'):
          final msg = await app.testOss(OssConfig.fromJson(body) ?? app.config.oss);
          await HubServer.json(req.response, 200, {'text': msg});
        case ('POST', 'startup'):
          final on = body['on'] == true;
          if (!Platform.isWindows) throw StateError('只有 Windows 支持开机自启');
          if (on) {
            WindowsStartup.install(Platform.resolvedExecutable);
          } else {
            WindowsStartup.uninstall();
          }
          await HubServer.json(req.response, 200, {'ok': true, 'startup': WindowsStartup.installed});
        default:
          await HubServer.json(req.response, 404, {'error': '没有这个接口'});
      }
    } catch (e) {
      await HubServer.json(req.response, 400, {'error': '$e'});
    }
    return true;
  }

  static Future<void> _text(HttpResponse res, int status, String text) async {
    res.statusCode = status;
    res.headers.contentType = ContentType('text', 'plain', charset: 'utf-8');
    res.write(text);
    await res.close();
  }
}

/// 管理页（不依赖任何外部文件，口袋盘电脑离线也能打开）。
const adminHtml = r'''<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>ResearchNote Hub</title>
<style>
:root{--b:#1f5fc8;--bg:#f4f6fb;--card:#fff;--t:#1d2433;--m:#5f6b7d;--ok:#1e8e3e;--bad:#c5221f;--line:#e3e8f2}
@media(prefers-color-scheme:dark){:root{--bg:#121722;--card:#1b2230;--t:#e6eaf2;--m:#98a3b5;--line:#2b3446}}
*{box-sizing:border-box}body{margin:0;font:14px/1.6 system-ui,"Microsoft YaHei",sans-serif;background:var(--bg);color:var(--t)}
header{background:var(--b);color:#fff;padding:14px 24px;display:flex;align-items:center;gap:12px}
header h1{font-size:18px;margin:0;font-weight:600}header .s{opacity:.85;font-size:13px}
main{max-width:1100px;margin:0 auto;padding:18px;display:grid;grid-template-columns:repeat(auto-fit,minmax(330px,1fr));gap:16px}
.card{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:16px 18px}
.card h2{font-size:15px;margin:0 0 10px;color:var(--b)}.wide{grid-column:1/-1}
.kv{display:grid;grid-template-columns:110px 1fr;gap:4px 10px}.kv div:nth-child(odd){color:var(--m)}
.dot{display:inline-block;width:9px;height:9px;border-radius:50%;background:var(--ok);margin-right:6px}.dot.off{background:var(--bad)}
input,select{font:inherit;padding:6px 8px;border:1px solid var(--line);border-radius:8px;background:transparent;color:inherit;width:100%}
label{display:block;margin:8px 0 2px;color:var(--m);font-size:13px}
button{font:inherit;border:0;border-radius:8px;padding:7px 14px;background:var(--b);color:#fff;cursor:pointer;margin:8px 8px 0 0}
button.g{background:transparent;color:var(--b);border:1px solid var(--b)}button:disabled{opacity:.5}
table{width:100%;border-collapse:collapse;font-size:13px}td,th{text-align:left;padding:5px 6px;border-bottom:1px solid var(--line)}
th{color:var(--m);font-weight:500}code,.mono{font-family:Consolas,monospace;font-size:12.5px;word-break:break-all}
.qr{text-align:center}.qr svg{max-width:240px;height:auto;border-radius:8px}
pre{background:rgba(127,127,127,.08);border-radius:8px;padding:10px;max-height:320px;overflow:auto;font-size:12px;margin:0;white-space:pre-wrap}
.msg{margin-top:8px;font-size:13px}.ok{color:var(--ok)}.bad{color:var(--bad)}.m{color:var(--m)}.row{display:flex;gap:10px}.row>*{flex:1}
</style></head><body>
<header><div><h1>ResearchNote Hub</h1><div class="s" id="sub">正在读取…</div></div></header>
<main>
<section class="card"><h2>运行状态</h2><div class="kv" id="state"></div></section>
<section class="card"><h2>手机、电脑怎么连</h2>
 <div class="qr" id="qr"></div>
 <p class="m">在应用的 设置 › 同步 里扫码或粘贴连接码。连接码里有 Hub 令牌和 OSS 设置，等同密码，只给自己的设备。</p>
 <button onclick="copyCode()">复制连接码</button><button class="g" onclick="resetToken()">重新生成令牌</button>
 <div class="msg" id="codeMsg"></div>
 <label>地址</label><div id="urls" class="mono"></div>
</section>
<section class="card"><h2>设置</h2>
 <div class="row"><div><label>端口</label><input id="port" type="number" min="1024" max="65535"></div>
 <div><label>修改后等待（分钟，0 仅手动）</label><input id="mirror" type="number" min="0" max="1440"></div></div>
 <label><input id="lan" type="checkbox" style="width:auto"> 允许同一局域网的设备直连</label>
 <label>额外地址（写进连接码，例如 Tailscale MagicDNS 名称，每行一个）</label><input id="extra" placeholder="http://pocketdrive.xxx.ts.net:8765">
 <label id="startupBox"><input id="startup" type="checkbox" style="width:auto" onchange="setStartup()"> 开机自动在后台运行（Windows）</label>
 <button onclick="save()">保存</button><div class="msg" id="setMsg"></div>
</section>
<section class="card"><h2>阿里云 OSS</h2>
 <div class="row"><div><label>Endpoint</label><input id="oe" placeholder="oss-cn-beijing.aliyuncs.com"></div><div><label>Bucket</label><input id="ob"></div></div>
 <div class="row"><div><label>AccessKey ID</label><input id="oi"></div><div><label>AccessKey Secret（留空表示不改）</label><input id="os" type="password"></div></div>
 <div class="row"><div><label>路径前缀</label><input id="op" placeholder="researchnote/"></div><div><label>地域（一般不用填）</label><input id="or"></div></div>
 <button onclick="saveOss()">保存 OSS</button><button class="g" onclick="testOss()">测试连接</button><button class="g" onclick="mirror()">立即同步</button>
 <button class="g" onclick="clearOss()">不用 OSS</button>
 <div class="msg" id="ossMsg"></div>
</section>
<section class="card wide"><h2>设备与存储</h2><div id="store" class="m"></div>
 <table id="devices"><thead><tr><th>设备</th><th>改动数</th><th>最近上传</th></tr></thead><tbody></tbody></table>
 <h2 style="margin-top:14px">最近连接</h2>
 <table id="clients"><thead><tr><th>地址</th><th>类型</th><th>请求数</th><th>最近</th></tr></thead><tbody></tbody></table>
</section>
<section class="card wide"><h2>日志</h2><pre id="log"></pre></section>
</main>
<script>
let S=null, token=sessionStorage.getItem('rnHubToken')||'';
const $=id=>document.getElementById(id);
async function api(name, body){
  const h={'X-RN-Admin':'1'}; if(token) h['Authorization']='Bearer '+token;
  const opt=body===undefined?{headers:h}:{method:'POST',headers:{...h,'Content-Type':'application/json'},body:JSON.stringify(body)};
  const r=await fetch('/admin/api/'+name,opt);
  if(r.status===401){token=prompt('从其他电脑打开管理页需要 Hub 令牌（在 Hub 所在电脑的 ResearchNoteHub.json 里）')||'';sessionStorage.setItem('rnHubToken',token);return api(name,body);}
  const j=await r.json(); if(!r.ok) throw new Error(j.error||r.status); return j;
}
function esc(s){return String(s??'').replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
function ago(ms){if(!ms)return '—';const s=(Date.now()-ms)/1000;if(s<60)return '刚刚';if(s<3600)return Math.round(s/60)+' 分钟前';if(s<86400)return Math.round(s/3600)+' 小时前';return new Date(ms).toLocaleString('zh-CN')}
function size(b){return b>1<<30?(b/(1<<30)).toFixed(2)+' GB':b>1<<20?(b/(1<<20)).toFixed(1)+' MB':(b/1024).toFixed(0)+' KB'}
async function load(first){
  try{S=await api('status');}catch(e){$('sub').textContent='读取失败：'+e.message;return}
  $('sub').textContent=`版本 ${S.version} · 端口 ${S.port} · 已运行 ${S.uptime}`;
  $('state').innerHTML=`<div>状态</div><div><span class="dot"></span>运行中</div>
   <div>启动时间</div><div>${esc(S.started)}</div><div>处理请求</div><div>${S.requests} 次</div>
   <div>数据文件夹</div><div class="mono">${esc(S.dataPath)}</div>
   <div>OSS 镜像</div><div>${S.oss?esc(S.mirror.text||'等待第一次同步'):'未设置（只用 Hub）'}</div>
   <div>局域网直连</div><div>${S.allowLan?'允许':'不允许'}</div>`;
  $('qr').innerHTML=S.qr; $('urls').innerHTML=S.urls.map(esc).join('<br>');
  if(first){$('port').value=S.port;$('mirror').value=S.mirrorSeconds/60;$('lan').checked=S.allowLan;$('extra').value=S.extraUrls.join(' ');
    if(S.oss){$('oe').value=S.oss.endpoint;$('ob').value=S.oss.bucket;$('oi').value=S.oss.accessKeyId;$('op').value=S.oss.prefix;$('or').value=S.oss.region||''}}
  $('startupBox').style.display=S.windows?'block':'none'; $('startup').checked=S.startup;
  $('store').textContent=`共 ${S.storage.objects} 个对象，${size(S.storage.bytes)}；只存加密后的数据。`;
  $('devices').tBodies[0].innerHTML=S.devices.map(d=>`<tr><td class="mono">${esc(d.id)}</td><td>${d.ops}</td><td>${ago(d.last)}</td></tr>`).join('')||'<tr><td colspan=3 class="m">还没有设备上传过</td></tr>';
  $('clients').tBodies[0].innerHTML=S.clients.map(c=>`<tr><td class="mono">${esc(c.address)}</td><td>${esc(c.kind)}</td><td>${c.count}</td><td>${ago(c.last)}</td></tr>`).join('')||'<tr><td colspan=4 class="m">还没有设备连过</td></tr>';
  $('log').textContent=S.log.join('\n'); $('log').scrollTop=1e9;
}
async function save(){
  const port=parseInt($('port').value,10); const msg=$('setMsg');
  try{const r=await api('settings',{port,allowLan:$('lan').checked,mirrorSeconds:60*parseInt($('mirror').value,10),extraUrls:$('extra').value.split(/[\s,]+/).filter(x=>x)});
    msg.className='msg ok';msg.textContent=r.text||'已保存';
    if(r.port&&r.port!==S.port){msg.textContent=`已改为端口 ${r.port}，正在跳转…（手机和电脑上的连接码需要重新扫一次）`;setTimeout(()=>location.href=`http://127.0.0.1:${r.port}/admin`,1800);}
    else load();}catch(e){msg.className='msg bad';msg.textContent=e.message}
}
function ossBody(){return{endpoint:$('oe').value.trim(),bucket:$('ob').value.trim(),accessKeyId:$('oi').value.trim(),accessKeySecret:$('os').value,prefix:$('op').value.trim(),region:$('or').value.trim()}}
async function saveOss(){const m=$('ossMsg');try{const r=await api('settings',{oss:ossBody()});m.className='msg ok';m.textContent=r.text||'已保存';$('os').value='';load()}catch(e){m.className='msg bad';m.textContent=e.message}}
async function clearOss(){if(!confirm('不再与 OSS 同步？OSS 上的数据不会删除。'))return;const m=$('ossMsg');try{await api('settings',{oss:null});m.className='msg ok';m.textContent='已停用 OSS';load()}catch(e){m.className='msg bad';m.textContent=e.message}}
async function testOss(){const m=$('ossMsg');m.className='msg m';m.textContent='正在测试…';try{const r=await api('oss_test',ossBody());m.className='msg';m.textContent=r.text}catch(e){m.className='msg bad';m.textContent=e.message}}
async function mirror(){const m=$('ossMsg');m.className='msg m';m.textContent='正在同步…';try{const r=await api('mirror',{});m.className='msg '+(r.ok?'ok':'bad');m.textContent=r.text||'完成';load()}catch(e){m.className='msg bad';m.textContent=e.message}}
async function resetToken(){if(!confirm('重新生成令牌后，所有设备都要重新扫一次连接码。继续？'))return;try{await api('token',{});token='';sessionStorage.removeItem('rnHubToken');$('codeMsg').textContent='已重新生成，请在各设备重新扫码';load()}catch(e){$('codeMsg').textContent=e.message}}
async function setStartup(){try{const r=await api('startup',{on:$('startup').checked});$('setMsg').textContent=r.startup?'已设为开机自动运行':'已取消开机自动运行'}catch(e){$('setMsg').textContent=e.message}}
async function copyCode(){try{await navigator.clipboard.writeText(S.code);$('codeMsg').textContent='已复制'}catch(e){prompt('复制下面的连接码',S.code)}}
load(true); setInterval(()=>load(false),5000);
</script></body></html>''';
