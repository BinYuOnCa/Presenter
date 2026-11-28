/**
 * Presenter 上传接收端（Google Apps Script 网页应用）
 *
 * 用法（详见 README“上传记录到 Google Drive”）：
 *   1. script.google.com 新建项目，把这个文件的内容贴进 Code.gs
 *   2. 项目设置 › 脚本属性：FOLDER_ID = 上传文件夹 ID；TOKEN = 暗号（openssl rand -hex 24）
 *   3. 部署 › 新建部署 › 网页应用：执行身份“我”，谁可以访问“任何人”；网址填进 config-local.json 的 upload.url
 *   4. 在编辑器里选函数 authorize › 运行一次，允许读取表格（读教会术语表要用）
 *
 * 写：Presenter 发来 JSON {token, folder, name, data(base64)}，存成 FOLDER_ID/folder/name；同名旧文件放进回收站。
 *     只能写进子文件夹（folder 不能为空），所以碰不到文件夹最上层的术语表。
 * 读：{token, action: "read", name: "glossary-local", known}，只能读 READABLE 里列出的名字，
 *     而且只在文件夹最上层找：Google 表格 glossary-local（第一个工作表导出成 csv）或上传的 glossary-local.csv，有两个时用最新的。
 *     known 和现在的版本一样时只回 {unchanged: true}。
 * 不能读别的文件，也不能删东西。换暗号 = 改脚本属性 TOKEN，旧暗号立刻失效。
 */
var READABLE = ['glossary-local'];

function doPost(e) {
  var props = PropertiesService.getScriptProperties();
  var req;
  try {
    req = JSON.parse(e.postData.contents);
  } catch (err) {
    return reply({ ok: false, error: 'bad request' });
  }
  if (!req.token || req.token !== props.getProperty('TOKEN')) return reply({ ok: false, error: 'bad token' });
  try {
    if (req.action === 'read') return reply(readFile(props, req));
  } catch (err) {
    return reply({ ok: false, error: String(err) });
  }
  var lock = LockService.getScriptLock();
  try {
    lock.waitLock(20000);
    var name = clean(req.name);
    var sub = clean(req.folder);
    if (!name || !sub || typeof req.data !== 'string') return reply({ ok: false, error: 'bad request' });
    var folder = subfolder(DriveApp.getFolderById(props.getProperty('FOLDER_ID')), sub);
    var blob = Utilities.newBlob(Utilities.base64Decode(req.data), 'text/plain', name);
    var old = folder.getFilesByName(name);
    while (old.hasNext()) old.next().setTrashed(true);   // 只留最新的一份
    var file = folder.createFile(blob);
    return reply({ ok: true, id: file.getId(), bytes: blob.getBytes().length });
  } catch (err) {
    return reply({ ok: false, error: String(err) });
  } finally {
    lock.releaseLock();
  }
}

/** 读文件夹最上层的 name（Google 表格）或 name.csv，回 {ok, found, version, name, data(base64 utf-8)} */
function readFile(props, req) {
  var base = String(req.name || '');
  if (READABLE.indexOf(base) < 0) return { ok: false, error: 'not readable' };
  var root = DriveApp.getFolderById(props.getProperty('FOLDER_ID'));
  var best = null;
  [base, base + '.csv'].forEach(function (n) {
    var it = root.getFilesByName(n);
    while (it.hasNext()) {
      var f = it.next();
      if (f.isTrashed()) continue;
      var isSheet = f.getMimeType() === MimeType.GOOGLE_SHEETS;
      if (n === base && !isSheet) continue;           // 没有 .csv 的名字只认 Google 表格
      if (!best || f.getLastUpdated() > best.getLastUpdated()) best = f;
    }
  });
  if (!best) return { ok: true, found: false };
  var version = best.getId() + '@' + best.getLastUpdated().toISOString();
  if (req.known && req.known === version) return { ok: true, found: true, unchanged: true, version: version };
  var bytes;
  if (best.getMimeType() === MimeType.GOOGLE_SHEETS) {
    var rows = SpreadsheetApp.openById(best.getId()).getSheets()[0].getDataRange().getDisplayValues();
    bytes = Utilities.newBlob(toCSV(rows)).getBytes();
  } else {
    bytes = best.getBlob().getBytes();
  }
  return { ok: true, found: true, version: version, name: best.getName(), data: Utilities.base64Encode(bytes) };
}

function toCSV(rows) {
  return rows.map(function (r) {
    return r.map(function (c) {
      var s = String(c);
      return /[",\r\n]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s;
    }).join(',');
  }).join('\n') + '\n';
}

/** 在编辑器里运行一次：让 Google 询问读取 Drive 和表格的权限 */
function authorize() {
  DriveApp.getFolderById(PropertiesService.getScriptProperties().getProperty('FOLDER_ID')).getName();
  SpreadsheetApp.getActiveSpreadsheet();
}

function subfolder(parent, name) {
  var it = parent.getFoldersByName(name);
  return it.hasNext() ? it.next() : parent.createFolder(name);
}

function clean(s) {
  return String(s || '').replace(/[\/\\:\u0000-\u001f]/g, '_').slice(0, 200);
}

function reply(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}
