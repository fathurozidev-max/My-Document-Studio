require "import"
import "android.widget.*"
import "android.view.*"
import "android.content.Intent"
import "android.app.AlertDialog"
import "android.text.InputType"
import "android.os.Handler"
import "android.os.Looper"
import "android.graphics.Color"
import "android.graphics.Paint"
import "android.graphics.Typeface"
import "android.graphics.pdf.PdfDocument"
import "java.io.File"
import "java.io.FileOutputStream"
import "java.io.FileInputStream"
import "java.io.OutputStreamWriter"
import "java.io.BufferedReader"
import "java.io.InputStreamReader"
import "java.util.zip.ZipOutputStream"
import "java.util.zip.ZipEntry"
import "java.net.URL"
import "java.net.HttpURLConnection"
import "org.json.JSONObject"
import "android.net.Uri"

activity.setTitle("My Document Studio 0.5.3")

local currentUri = nil
local draftPrefs = activity.getSharedPreferences("my_document_studio_drafts", 0)
local undoStack, redoStack = {}, {}
local clearDraft, resetHistory
local historyApplying = false
local MAX_HISTORY = 100
local currentName = "Dokumen Baru"
local dirty = false
local suppressDirty = false
local editor, titleBox, statusView, countView, formatSpinner
local selectedFormat = "DOCX"
local PAGE_BREAK = "[[PEMISAH_HALAMAN]]"
local TOC_MARKER = "[[DAFTAR_ISI_OTOMATIS]]"
local formats = {"DOCX - Microsoft Word", "PDF - Dokumen baca", "TXT - Teks biasa", "RTF - Rich Text", "HTML - Halaman web", "MD - Markdown"}
local formatCodes = {"docx", "pdf", "txt", "rtf", "html", "md"}
local mimeTypes = {"application/vnd.openxmlformats-officedocument.wordprocessingml.document", "application/pdf", "text/plain", "application/rtf", "text/html", "text/markdown"}

local function announce(s)
  if statusView then statusView.setText(tostring(s)) end
  if service then pcall(function() service.speak(tostring(s)) end) end
end
local function toast(s) Toast.makeText(activity, tostring(s), Toast.LENGTH_SHORT).show() end

-- Pemeriksa pembaruan My Document Studio.
-- Manifest versi dikelola pemilik repositori dan dibaca melalui HTTPS.
local APP_VERSION = "0.5.3"
local UPDATE_MANIFEST_URL = "https://raw.githubusercontent.com/fathurozidev-max/My-Document-Studio/main/version.json"
local UPDATE_PAGE_URL = "https://github.com/fathurozidev-max/My-Document-Studio/releases/latest"
local UPDATE_PREFS_NAME = "my_document_studio_updater"
local AUTO_CHECK_INTERVAL = 30 * 60 * 1000
local updateCheckRunning = false

local function versionIsNewer(remote, localVersion)
  local function parts(value)
    local result = {}
    for part in tostring(value or ""):gmatch("%d+") do
      result[#result+1] = tonumber(part) or 0
    end
    return result
  end
  local a, b = parts(remote), parts(localVersion)
  local count = math.max(#a, #b)
  for i=1,count do
    local av, bv = a[i] or 0, b[i] or 0
    if av > bv then return true end
    if av < bv then return false end
  end
  return false
end

local function showUpdateNotice(version, notes, pageUrl)
  local message = "Versi terbaru: "..tostring(version).."\nVersi terpasang: "..APP_VERSION
  if notes ~= "" then message = message.."\n\nCatatan pembaruan:\n"..notes end
  message = message.."\n\nSilakan buka halaman unduhan untuk memasang versi terbaru."
  AlertDialog.Builder(activity)
    .setTitle("Pembaruan My Document Studio tersedia")
    .setMessage(message)
    .setPositiveButton("Buka halaman unduhan", function()
      local ok, err = pcall(function()
        activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(pageUrl)))
      end)
      if not ok then announce("Tidak dapat membuka halaman unduhan: "..tostring(err)) end
    end)
    .setNegativeButton("Nanti", nil)
    .show()
end

local function readUpdateManifest()
  local connection = nil
  local reader = nil
  local ok, result = pcall(function()
    local freshUrl = UPDATE_MANIFEST_URL .. "?t=" .. tostring(os.time())
    connection = URL(freshUrl).openConnection()
    connection.setRequestMethod("GET")
    connection.setConnectTimeout(10000)
    connection.setReadTimeout(10000)
    connection.setUseCaches(false)
    connection.setRequestProperty("Cache-Control", "no-cache")
    local code = connection.getResponseCode()
    if code ~= 200 then error("Server mengembalikan kode "..tostring(code)) end
    reader = BufferedReader(InputStreamReader(connection.getInputStream(), "UTF-8"))
    local lines = {}
    local line = reader.readLine()
    while line ~= nil do
      lines[#lines+1] = tostring(line)
      line = reader.readLine()
    end
    local data = JSONObject(table.concat(lines, "\n"))
    local version = tostring(data.optString("version", ""))
    if version == "" then error("Nomor versi tidak ditemukan di version.json") end
    local notes = tostring(data.optString("changelog", ""))
    local page = tostring(data.optString("download_url", UPDATE_PAGE_URL))
    if page == "" then page = UPDATE_PAGE_URL end
    return {version=version, changelog=notes, download_url=page}
  end)
  if reader ~= nil then pcall(function() reader.close() end) end
  if connection ~= nil then pcall(function() connection.disconnect() end) end
  if not ok then return nil, tostring(result) end
  return result
end

local function checkForUpdates(manual)
  local prefs = activity.getSharedPreferences(UPDATE_PREFS_NAME, 0)
  if updateCheckRunning then return end
  updateCheckRunning = true

  local runnable = luajava.createProxy("java.lang.Runnable", {
    run = function()
      local info, err = readUpdateManifest()
      activity.runOnUiThread(luajava.createProxy("java.lang.Runnable", {
        run = function()
          updateCheckRunning = false
          if info == nil then
            if manual then announce("Pemeriksaan pembaruan gagal. Periksa koneksi internet dan coba lagi.") end
            return
          end

          prefs.edit().putLong("last_check", os.time() * 1000).apply()
          if versionIsNewer(info.version, APP_VERSION) then
            local notified = tostring(prefs.getString("notified_version", ""))
            if manual or notified ~= info.version then
              prefs.edit().putString("notified_version", info.version).apply()
              showUpdateNotice(info.version, info.changelog, info.download_url)
            end
          elseif manual then
            announce("My Document Studio sudah menggunakan versi terbaru, "..APP_VERSION..".")
          end
        end
      }))
    end
  })
  local started, startError = pcall(function()
    luajava.newInstance("java.lang.Thread", runnable).start()
  end)
  if not started then
    updateCheckRunning = false
    if manual then announce("Tidak dapat memulai pemeriksaan pembaruan: "..tostring(startError)) end
  end
end

local function trim(s) return tostring(s or ""):gsub("^%s+",""):gsub("%s+$","") end
local function safeBase(s)
  s=trim(s):gsub("[\\/:*?\"<>|]","_"):gsub("%.[%w]+$","")
  if s=="" then s="Dokumen" end
  return s
end
local function getText() return tostring(editor.getText()) end
local function xmlEscape(s)
  return tostring(s):gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"):gsub('"',"&quot;"):gsub("'","&apos;")
end
local function rtfEscape(s)
  s=tostring(s):gsub("\\","\\\\"):gsub("{","\\{"):gsub("}","\\}")
  s=s:gsub("\r\n","\n"):gsub("\r","\n"):gsub("\n","\\par\n")
  return s
end
local function markdownToHtml(s)
  local out={}
  local lines={}
  for line in (tostring(s).."\n"):gmatch("(.-)\n") do lines[#lines+1]=line end
  local headings={}
  for _,line in ipairs(lines) do
    local hashes,body=line:match("^(#+)%s+(.+)$")
    if hashes then headings[#headings+1]={level=math.min(#hashes,3), title=body} end
  end
  local headingIndex=0
  for _,line in ipairs(lines) do
    local h, body=line:match("^(#+)%s+(.+)$")
    if line==PAGE_BREAK then
      out[#out+1]='<div style="break-before:page;page-break-before:always"></div>'
    elseif line==TOC_MARKER then
      out[#out+1]="<h1>Daftar Isi</h1><ol>"
      for i,item in ipairs(headings) do
        out[#out+1]='<li style="margin-left:'..tostring((item.level-1)*18)..'px"><a href="#judul'..i..'">'..xmlEscape(item.title)..'</a></li>'
      end
      out[#out+1]="</ol>"
    elseif h then
      headingIndex=headingIndex+1
      local level=math.min(#h,3)
      out[#out+1]='<h'..level..' id="judul'..headingIndex..'">'..xmlEscape(body)..'</h'..level..'>'
    elseif line:match("^%s*[-*]%s+") then
      out[#out+1]="<p>&bull; "..xmlEscape(line:gsub("^%s*[-*]%s+","")).."</p>"
    elseif line:match("^%s*%d+%.%s+") then
      out[#out+1]="<p>"..xmlEscape(line).."</p>"
    elseif trim(line)=="" then out[#out+1]="<p></p>"
    else out[#out+1]="<p>"..xmlEscape(line).."</p>" end
  end
  return "<!doctype html><html lang=\"id\"><head><meta charset=\"utf-8\"><title>Dokumen</title><style>body{font-family:Arial,sans-serif;line-height:1.6;margin:2.5cm}h1,h2,h3{color:#243b53}a{color:inherit;text-decoration:none}</style></head><body>"..table.concat(out,"\n").."</body></html>"
end
local function makeDocx(path, text)
  local function entry(z, name, value)
    z.putNextEntry(ZipEntry(name)); z.write(tostring(value):getBytes("UTF-8")); z.closeEntry()
  end
  local paras={}
  for line in (tostring(text).."\n"):gmatch("(.-)\n") do
    if line == PAGE_BREAK then
      paras[#paras+1] = '<w:p><w:r><w:br w:type="page"/></w:r></w:p>'
    elseif line == TOC_MARKER then
      paras[#paras+1] = '<w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> TOC \\o "1-3" \\h \\z \\u </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>Daftar isi akan diperbarui oleh aplikasi pengolah DOCX yang mendukung daftar isi otomatis.</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>'
    else
      local escaped=xmlEscape(line)
      local pPr=""
      local content=escaped
      local hashes, heading=line:match("^(#+)%s+(.+)$")
      if hashes then
        local level=math.min(#hashes,3)
        content=xmlEscape(heading)
        pPr='<w:pPr><w:pStyle w:val="Heading'..level..'"/></w:pPr>'
      end
      paras[#paras+1]="<w:p>"..pPr.."<w:r><w:t xml:space=\"preserve\">"..content.."</w:t></w:r></w:p>"
    end
  end
  local document='<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:body>'..table.concat(paras)..'<w:sectPr><w:footerReference w:type="default" r:id="rIdFooter"/><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/></w:sectPr></w:body></w:document>'
  local contentTypes='<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>'
  local rels='<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>'
  local styles='<?xml version="1.0" encoding="UTF-8"?><w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:style w:type="paragraph" w:styleId="Normal"><w:name w:val="Normal"/></w:style><w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:uiPriority w:val="9"/><w:qFormat/><w:pPr><w:outlineLvl w:val="0"/></w:pPr></w:style><w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:uiPriority w:val="9"/><w:qFormat/><w:pPr><w:outlineLvl w:val="1"/></w:pPr></w:style><w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/><w:uiPriority w:val="9"/><w:qFormat/><w:pPr><w:outlineLvl w:val="2"/></w:pPr></w:style></w:styles>'
  local settings='<?xml version="1.0" encoding="UTF-8"?><w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:updateFields w:val="true"/></w:settings>'
  local docRels='<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rIdSettings" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/><Relationship Id="rIdFooter" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/></Relationships>'
  local footer='<?xml version="1.0" encoding="UTF-8"?><w:ftr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:t>Halaman </w:t></w:r><w:fldSimple w:instr="PAGE"><w:r><w:t>1</w:t></w:r></w:fldSimple></w:p></w:ftr>'
  contentTypes=contentTypes:gsub('</Types>','<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/><Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/></Types>')
  local f=File(path); local z=ZipOutputStream(FileOutputStream(f))
  local ok,err=pcall(function() entry(z,"[Content_Types].xml",contentTypes); entry(z,"_rels/.rels",rels); entry(z,"word/document.xml",document); entry(z,"word/styles.xml",styles); entry(z,"word/settings.xml",settings); entry(z,"word/footer1.xml",footer); entry(z,"word/_rels/document.xml.rels",docRels); z.close() end)
  if not ok then pcall(function() z.close() end); return false,tostring(err) end
  return true
end
local function makePdf(path, text)
  local pdf=PdfDocument()
  local paint=Paint(); paint.setColor(Color.BLACK); paint.setTextSize(11); paint.setAntiAlias(true)
  local pageNo=1; local page=nil; local canvas=nil; local y=56; local x=48; local maxWidth=499; local lineHeight=17
  local function newPage()
    local info=PdfDocument.PageInfo.Builder(595,842,pageNo).create()
    page=pdf.startPage(info); canvas=page.getCanvas(); y=56
  end
  local function finishPage()
    if page then
      paint.setTextSize(9)
      canvas.drawText("Halaman "..tostring(pageNo), 500, 820, paint)
      paint.setTextSize(11)
      pdf.finishPage(page); page=nil
    end
  end
  newPage()
  local function drawLine(line)
    if y>785 then finishPage(); pageNo=pageNo+1; newPage() end
    canvas.drawText(line, x, y, paint); y=y+lineHeight
  end
  local sourceLines={}
  for paragraph in (tostring(text).."\n"):gmatch("(.-)\n") do sourceLines[#sourceLines+1]=paragraph end
  local headings={}
  for index,paragraph in ipairs(sourceLines) do
    local hashes,heading=paragraph:match("^(#+)%s+(.+)$")
    if hashes then headings[#headings+1]={index=index, level=math.min(#hashes,3), title=heading} end
  end
  local simulatedPage,simulatedY=1,56
  local pageByLine={}
  local function simulateLine()
    if simulatedY>785 then simulatedPage=simulatedPage+1; simulatedY=56 end
    simulatedY=simulatedY+lineHeight
  end
  local function simulateParagraph(value)
    local clean=value:gsub("^#+%s*","")
    if clean=="" then simulateLine(); return end
    local line=""
    for word in clean:gmatch("%S+") do
      local candidate=(line=="" and word or line.." "..word)
      if paint.measureText(candidate)>maxWidth and line~="" then simulateLine(); line=word else line=candidate end
    end
    if line~="" then simulateLine() end
    simulateLine()
  end
  local headingAt={}
  for _,h in ipairs(headings) do headingAt[h.index]=h end
  for index,paragraph in ipairs(sourceLines) do
    if paragraph==PAGE_BREAK then simulatedPage=simulatedPage+1; simulatedY=56
    elseif paragraph==TOC_MARKER then
      simulateLine(); simulateLine()
      for _,h in ipairs(headings) do simulateParagraph(string.rep("  ",h.level-1)..h.title.."  ........  888") end
      simulateLine()
    else
      if headingAt[index] then pageByLine[index]=simulatedPage end
      simulateParagraph(paragraph)
    end
  end
  local tocLines={}
  for _,h in ipairs(headings) do
    tocLines[#tocLines+1]=string.rep("  ",h.level-1)..h.title.."  ........  "..tostring(pageByLine[h.index] or 1)
  end
  local function drawParagraph(paragraph)
    local clean=paragraph:gsub("^#+%s*","")
    if clean=="" then drawLine("") else
      local words={}
      for word in clean:gmatch("%S+") do words[#words+1]=word end
      local line=""
      for _,word in ipairs(words) do
        local candidate=(line=="" and word or line.." "..word)
        if paint.measureText(candidate)>maxWidth and line~="" then drawLine(line); line=word else line=candidate end
      end
      if line~="" then drawLine(line) end
      drawLine("")
    end
  end
  for _,paragraph in ipairs(sourceLines) do
    if paragraph==PAGE_BREAK then
      finishPage(); pageNo=pageNo+1; newPage()
    elseif paragraph==TOC_MARKER then
      drawLine("DAFTAR ISI"); drawLine("")
      if #tocLines==0 then drawLine("Belum ada judul. Gunakan tombol Judul 1, Judul 2, atau Judul 3.")
      else for _,entryText in ipairs(tocLines) do drawParagraph(entryText) end end
      drawLine("")
    else drawParagraph(paragraph) end
  end
  finishPage()
  local out=FileOutputStream(File(path)); pdf.writeTo(out); out.flush(); out.close(); pdf.close()
  return true
end
local function makeOutput(fmt, text)
  if fmt=="txt" then return tostring(text):gsub("%[%[PEMISAH_HALAMAN%]%]", "\f") end
  if fmt=="md" then return text end
  if fmt=="html" then return markdownToHtml(text) end
  if fmt=="rtf" then
    local rtf=rtfEscape(text):gsub("%[%[PEMISAH_HALAMAN%]%]", "\\page "):gsub("%[%[DAFTAR_ISI_OTOMATIS%]%]", "Daftar isi: perbarui menggunakan aplikasi pengolah dokumen.")
    return "{\\rtf1\\ansi\\deff0 {\\fonttbl{\\f0 Arial;}}\\f0\\fs22 "..rtf.."}"
  end
  return text
end
local function writeStream(uri, fmt, text)
  local tempPath=nil
  if fmt=="docx" or fmt=="pdf" then
    tempPath=tostring(activity.getCacheDir().getAbsolutePath()).."/mds_export."..fmt
    local ok,err
    if fmt=="docx" then ok,err=makeDocx(tempPath,text)
    else ok,err=pcall(makePdf,tempPath,text); if not ok then err=tostring(err) end end
    if not ok then return false,tostring(err) end
    local input=nil; local output=nil
    local copied,copyError=pcall(function()
      input=FileInputStream(File(tempPath))
      output=activity.getContentResolver().openOutputStream(uri,"w")
      if output==nil then error("Tujuan penyimpanan tidak dapat dibuka") end
      local buffer=byte[8192]
      while true do
        local n=input.read(buffer)
        if n==-1 then break end
        output.write(buffer,0,n)
      end
      output.flush(); output.close(); output=nil
      input.close(); input=nil
    end)
    if output~=nil then pcall(function() output.close() end) end
    if input~=nil then pcall(function() input.close() end) end
    pcall(function() File(tempPath).delete() end)
    if not copied then return false,tostring(copyError) end
    return true
  end
  local output=nil
  local ok,err=pcall(function()
    output=activity.getContentResolver().openOutputStream(uri,"w")
    if output==nil then error("Tujuan penyimpanan tidak dapat dibuka") end
    local writer=OutputStreamWriter(output,"UTF-8")
    writer.write(makeOutput(fmt,text)); writer.flush(); writer.close(); output=nil
  end)
  if output~=nil then pcall(function() output.close() end) end
  if not ok then return false,tostring(err) end
  return true
end
local function getFormatIndex()
  local pos=formatSpinner.getSelectedItemPosition()+1
  return formatCodes[pos],mimeTypes[pos]
end
local function suggestedName()
  local fmt=getFormatIndex()
  return safeBase(titleBox.getText()).."."..fmt
end
local function saveAs()
  local fmt,mime=getFormatIndex()
  local intent=Intent(Intent.ACTION_CREATE_DOCUMENT)
  intent.addCategory(Intent.CATEGORY_OPENABLE); intent.setType(mime)
  intent.putExtra(Intent.EXTRA_TITLE,suggestedName())
  activity.startActivityForResult(intent,4102)
end
local function saveCurrent()
  if currentUri==nil then saveAs(); return end
  local fmt=getFormatIndex(); local ok,err=writeStream(currentUri,fmt,getText())
  if ok then dirty=false; clearDraft(); announce("Dokumen berhasil disimpan dalam format "..fmt:upper()) else announce("Gagal menyimpan dokumen: "..tostring(err)) end
end
local function confirmDiscard(action)
  if not dirty then action(); return end
  AlertDialog.Builder(activity).setTitle("Perubahan belum disimpan").setMessage("Simpan perubahan sebelum melanjutkan?")
    .setPositiveButton("Simpan",function() saveAs() end)
    .setNegativeButton("Buang perubahan",function() action() end)
    .setNeutralButton("Batal",nil).show()
end
local function newDocument()
  confirmDiscard(function() currentUri=nil; currentName="Dokumen Baru"; titleBox.setText(currentName); historyApplying=true; editor.setText(""); historyApplying=false; resetHistory(); clearDraft(); dirty=false; announce("Dokumen baru siap") end)
end
local function openDocument()
  confirmDiscard(function()
    local intent=Intent(Intent.ACTION_OPEN_DOCUMENT); intent.addCategory(Intent.CATEGORY_OPENABLE); intent.setType("text/*")
    activity.startActivityForResult(intent,4101)
  end)
end
function onActivityResult(requestCode,resultCode,data)
  if resultCode~=-1 or data==nil then announce("Pemilihan berkas dibatalkan"); return end
  local uri=data.getData(); if uri==nil then announce("Berkas tidak ditemukan"); return end
  if requestCode==4101 then
    local stream=activity.getContentResolver().openInputStream(uri)
    if stream==nil then announce("Tidak dapat membuka berkas"); return end
    local reader=BufferedReader(InputStreamReader(stream,"UTF-8")); local lines={}; local line=reader.readLine()
    while line~=nil do lines[#lines+1]=tostring(line); line=reader.readLine() end
    reader.close(); currentUri=uri; currentName=tostring(uri.getLastPathSegment() or "Dokumen")
    titleBox.setText(currentName); historyApplying=true; editor.setText(table.concat(lines,"\n")); historyApplying=false; resetHistory(); clearDraft(); dirty=false
    announce("Berkas teks dibuka. Untuk DOCX atau PDF, gunakan aplikasi pembaca yang sesuai.")
  elseif requestCode==4102 then
    local fmt=getFormatIndex(); local ok,err=writeStream(uri,fmt,getText())
    if ok then currentUri=uri; currentName=suggestedName(); dirty=false; clearDraft(); announce("Berhasil menyimpan sebagai "..fmt:upper())
    else announce("Gagal menyimpan: "..tostring(err)) end
  end
end
local function updateCount()
  local s=getText(); local words=0; for _ in s:gmatch("%S+") do words=words+1 end
  local chars=utf8.len(s) or #s; local paras=0; local breaks=0
  for line in (s.."\n"):gmatch("(.-)\n") do
    if trim(line)~="" and line~=PAGE_BREAK and line~=TOC_MARKER then paras=paras+1 end
    if line==PAGE_BREAK then breaks=breaks+1 end
  end
  countView.setText("Kata "..words.."  |  Karakter "..chars.."  |  Paragraf "..paras.."  |  Pemisah halaman "..breaks)
end

local function saveDraft()
  if editor == nil then return end
  local content=getText()
  local edit=draftPrefs.edit()
  if content=="" then
    edit.remove("content").remove("title").apply()
  else
    edit.putString("content",content).putString("title",tostring(titleBox.getText())).apply()
  end
end

clearDraft = function()
  draftPrefs.edit().remove("content").remove("title").apply()
end

local function pushHistory(stack, value)
  if #stack>0 and stack[#stack]==value then return end
  stack[#stack+1]=value
  while #stack>MAX_HISTORY do table.remove(stack,1) end
end

resetHistory = function()
  undoStack={}; redoStack={}
end

local function undoEdit()
  if #undoStack==0 then announce("Belum ada perubahan yang bisa diurungkan"); return end
  pushHistory(redoStack,getText())
  local previous=table.remove(undoStack)
  historyApplying=true; editor.setText(previous); editor.setSelection(editor.length()); historyApplying=false
  dirty=true; saveDraft(); updateCount(); announce("Perubahan terakhir diurungkan")
end

local function redoEdit()
  if #redoStack==0 then announce("Tidak ada perubahan yang bisa diulangi"); return end
  pushHistory(undoStack,getText())
  local nextText=table.remove(redoStack)
  historyApplying=true; editor.setText(nextText); editor.setSelection(editor.length()); historyApplying=false
  dirty=true; saveDraft(); updateCount(); announce("Perubahan diulangi")
end

local function showOutline()
  local content=getText(); local labels={}; local positions={}; local pos=0
  for line in (content.."\n"):gmatch("(.-)\n") do
    local hashes,heading=line:match("^(#+)%s+(.+)$")
    if hashes then
      local level=math.min(#hashes,3)
      labels[#labels+1]=string.rep("  ",level-1).."Judul "..level..": "..heading
      positions[#positions+1]=pos
    end
    local ok,length=pcall(function() return luajava.newInstance("java.lang.String",line).length() end)
    pos=pos+(ok and tonumber(length) or #line)+1
  end
  if #labels==0 then announce("Belum ada judul untuk dinavigasi"); return end
  local list=ListView(activity)
  local adapter=ArrayAdapter(activity,android.R.layout.simple_list_item_1,labels)
  list.setAdapter(adapter)
  local dialog=AlertDialog.Builder(activity).setTitle("Navigasi judul dokumen").setView(list).setNegativeButton("Tutup",nil).create()
  list.setOnItemClickListener(luajava.createProxy("android.widget.AdapterView$OnItemClickListener",{
    onItemClick=function(parent,view,position,id)
      dialog.dismiss(); editor.requestFocus(); editor.setSelection(math.min(positions[position+1],editor.length()))
      announce("Menuju "..labels[position+1])
    end
  }))
  dialog.show()
end

local insertText
local function insertTemplate(kind, confirmed)
  if getText()~="" and not confirmed then
    AlertDialog.Builder(activity).setTitle("Sisipkan template")
      .setMessage("Form template akan disisipkan pada posisi kursor dan tidak menghapus tulisan yang sudah ada.")
      .setPositiveButton("Lanjutkan",function() insertTemplate(kind, true) end)
      .setNegativeButton("Batal",nil).show()
    return
  end
  local templates={
    novel={
      {"Judul novel","heading"},{"Sinopsis","body"},{"Tokoh dan karakter","body"},
      {"Bab 1. Awal cerita","body"},{"Bab 2. Konflik","body"},{"Bab 3. Puncak konflik","body"},{"Bab 4. Penyelesaian","body"}
    },
    cerpen={
      {"Judul cerita pendek","heading"},{"Pembuka","body"},{"Munculnya masalah","body"},{"Puncak cerita","body"},{"Penyelesaian","body"}
    },
    puisi={
      {"Judul puisi","heading"},{"Tema","line"},{"Bait 1","body"},{"Bait 2","body"},{"Bait 3","body"}
    },
    artikel={
      {"Judul artikel","heading"},{"Nama penulis","line"},{"Tanggal publikasi","line"},{"Pendahuluan","body"},{"Pembahasan","body"},{"Kesimpulan","body"},{"Referensi","body"}
    },
    makalah={
      {"Judul makalah","heading"},{"Nama penyusun","line"},{"Instansi","line"},{"Tahun penyusunan","line"},{"Kata pengantar","body"},{"BAB I. Pendahuluan","heading"},{"Latar belakang","body"},{"Rumusan masalah","body"},{"Tujuan","body"},{"BAB II. Pembahasan","heading"},{"Pembahasan materi","body"},{"BAB III. Penutup","heading"},{"Kesimpulan","body"},{"Saran","body"},{"Daftar pustaka","body"}
    },
    laporan={
      {"Judul laporan kegiatan","heading"},{"Nama kegiatan","line"},{"Penyelenggara","line"},{"Hari dan tanggal","line"},{"Tempat","line"},{"BAB I. Pendahuluan","heading"},{"Latar belakang","body"},{"Tujuan kegiatan","body"},{"BAB II. Pelaksanaan","heading"},{"Waktu dan tempat","body"},{"Peserta dan susunan acara","body"},{"Hasil kegiatan","body"},{"BAB III. Penutup","heading"},{"Kesimpulan","body"},{"Evaluasi dan saran","body"},{"Lampiran","body"}
    },
    proposal={
      {"Judul proposal kegiatan","heading"},{"Nama kegiatan","line"},{"Penyelenggara","line"},{"Waktu pelaksanaan","line"},{"Tempat pelaksanaan","line"},{"Latar belakang","body"},{"Dasar kegiatan","body"},{"Tujuan","body"},{"Tema dan bentuk kegiatan","body"},{"Sasaran peserta","body"},{"Waktu dan susunan acara","body"},{"Susunan panitia","body"},{"Rencana anggaran","body"},{"Penutup","body"}
    },
    notulen={
      {"Nama rapat","heading"},{"Hari dan tanggal","line"},{"Waktu","line"},{"Tempat atau media rapat","line"},{"Pimpinan rapat","line"},{"Notulis","line"},{"Peserta","body"},{"Agenda rapat","body"},{"Jalannya rapat","body"},{"Keputusan rapat","body"},{"Tindak lanjut","body"},{"Penutup","body"}
    },
    surat={
      {"Kop surat","body"},{"Nomor surat","line"},{"Lampiran","line"},{"Perihal","line"},{"Tanggal surat","line"},{"Tujuan surat","line"},{"Alamat tujuan","body"},{"Salam pembuka","line"},{"Isi surat","body"},{"Salam penutup","line"},{"Jabatan pengirim","line"},{"Nama pengirim","line"}
    },
    cv={
      {"Nama lengkap","line"},{"Tempat dan tanggal lahir","line"},{"Alamat","body"},{"Nomor telepon","line"},{"Email","line"},{"Profil singkat","body"},{"Pendidikan","body"},{"Pengalaman kerja","body"},{"Keterampilan","body"},{"Pelatihan dan sertifikat","body"},{"Referensi","body"}
    },
    usaha={
      {"Nama usaha","line"},{"Nama pemilik","line"},{"Lokasi usaha","line"},{"Bidang usaha","line"},{"Ringkasan usaha","body"},{"Masalah dan peluang pasar","body"},{"Produk atau layanan","body"},{"Target pelanggan","body"},{"Pemasaran dan penjualan","body"},{"Operasional","body"},{"Modal dan biaya","body"},{"Risiko dan solusi","body"},{"Target pengembangan","body"}
    },
    ebook={
      {"Judul e-book","heading"},{"Subjudul","line"},{"Nama penulis","line"},{"Tentang buku ini","body"},{"Kata pengantar","body"},{"BAB 1","heading"},{"Subbab 1.1","body"},{"BAB 2","heading"},{"Subbab 2.1","body"},{"BAB 3","heading"},{"Subbab 3.1","body"},{"Penutup","body"},{"Tentang penulis","body"},{"Referensi","body"}
    }
  }
  local fields=templates[kind]
  if not fields then announce("Template tidak ditemukan"); return end

  local formScroll=ScrollView(activity)
  local formLayout=LinearLayout(activity); formLayout.setOrientation(1); formLayout.setPadding(18,8,18,8)
  formScroll.addView(formLayout)
  local inputs={}
  for i,field in ipairs(fields) do
    local label=TextView(activity); label.setText(field[1]); label.setTextSize(15); label.setTypeface(Typeface.DEFAULT,Typeface.BOLD); label.setPadding(0,12,0,4); formLayout.addView(label)
    local input=EditText(activity)
    input.setTextSize(16)
    input.setHint("")
    input.setContentDescription(field[1])
    input.setSingleLine(field[2]=="line")
    if field[2]~="line" then
      input.setGravity(Gravity.TOP)
      input.setMinLines(2)
      input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES)
    else
      input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES)
    end
    input.setPadding(10,10,10,10)
    formLayout.addView(input,LinearLayout.LayoutParams(-1,-2))
    inputs[i]=input
  end
  local dialog=AlertDialog.Builder(activity)
    .setTitle("Isi template secara bertahap")
    .setView(formScroll)
    .setPositiveButton("Masukkan ke dokumen",nil)
    .setNegativeButton("Batal",nil)
    .create()
  dialog.setOnShowListener(luajava.createProxy("android.content.DialogInterface$OnShowListener",{
    onShow=function()
      dialog.getButton(-1).setOnClickListener(function()
        local out={}
        for i,field in ipairs(fields) do
          local value=tostring(inputs[i].getText()):gsub("^%s+",""):gsub("%s+$","")
          -- Label hanya untuk membantu navigasi formulir, bukan isi dokumen.
          -- Kolom kosong dilewati agar tidak menghasilkan judul atau baris kosong.
          if value~="" then
            if field[2]=="heading" then
              out[#out+1]="## "..value
            else
              out[#out+1]=value
            end
          end
        end
        if #out==0 then
          announce("Belum ada isi yang dimasukkan")
          return
        end
        local content=table.concat(out,"\n\n")
        if getText()~="" then content="\n"..content end
        insertText(content.."\n")
        dialog.dismiss()
        announce("Form template berhasil dimasukkan. Setiap bagian sudah disusun sesuai urutan.")
      end)
    end
  }))
  dialog.show()
end

local function chooseTemplate()
  local keys={"novel","cerpen","puisi","artikel","makalah","laporan","proposal","notulen","surat","cv","usaha","ebook"}
  local names={"Novel lengkap","Cerita pendek","Puisi","Artikel","Makalah","Laporan kegiatan","Proposal kegiatan","Notulen rapat","Surat resmi","Curriculum Vitae atau CV","Rencana usaha","E-book"}
  local list=ListView(activity)
  list.setAdapter(ArrayAdapter(activity,android.R.layout.simple_list_item_1,names))
  local dialog=AlertDialog.Builder(activity).setTitle("Pilih template siap pakai").setView(list).setNegativeButton("Batal",nil).create()
  list.setOnItemClickListener(luajava.createProxy("android.widget.AdapterView$OnItemClickListener",{
    onItemClick=function(parent,view,position,id)
      dialog.dismiss()
      insertTemplate(keys[position+1])
    end
  }))
  dialog.show()
end
local function addButton(parent,label,callback)
  local b=Button(activity); b.setText(label); b.setContentDescription(label); b.setAllCaps(false)
  b.setTextSize(15); b.setOnClickListener(function() callback() end)
  local lp=LinearLayout.LayoutParams(-1,-2); lp.setMargins(0,3,0,3); parent.addView(b,lp); return b
end
local function section(parent,label)
  local t=TextView(activity); t.setText(label); t.setTextSize(18); t.setTypeface(Typeface.DEFAULT,Typeface.BOLD); t.setTextColor(Color.rgb(30,70,105)); t.setPadding(0,20,0,8); parent.addView(t)
end
local function askText(title,hint,callback)
  local input=EditText(activity); input.setHint(hint); input.setSingleLine(true)
  AlertDialog.Builder(activity).setTitle(title).setView(input).setPositiveButton("Terapkan",function() callback(tostring(input.getText())) end).setNegativeButton("Batal",nil).show()
end
insertText = function(value)
  local a=editor.getSelectionStart(); local b=editor.getSelectionEnd(); if a<0 then a=editor.length() end; if b<0 then b=a end
  editor.getText().replace(math.min(a,b),math.max(a,b),value); editor.setSelection(math.min(a,b)+#value); dirty=true; updateCount()
end
local function findText()
  askText("Cari teks","Masukkan kata",function(q)
    if q=="" then announce("Kata pencarian kosong"); return end
    local s=getText(); local p=s:find(q,math.max(1,editor.getSelectionEnd()+1),true) or s:find(q,1,true)
    if p then editor.requestFocus(); editor.setSelection(p-1,p-1+#q); announce("Teks ditemukan") else announce("Teks tidak ditemukan") end
  end)
end
local function replaceText()
  askText("Cari teks","Teks yang dicari",function(q)
    if q=="" then announce("Teks pencarian kosong"); return end
    askText("Ganti dengan","Teks pengganti",function(r)
      local s=getText(); local n=0; local out={}; local at=1
      while true do local a,b=s:find(q,at,true); if not a then out[#out+1]=s:sub(at); break end
        out[#out+1]=s:sub(at,a-1); out[#out+1]=r; at=b+1; n=n+1 end
      if n>0 then editor.setText(table.concat(out)); dirty=true; announce("Mengganti "..n.." bagian"); updateCount() else announce("Teks tidak ditemukan") end
    end)
  end)
end

local function insertPageBreak()
  insertText("\n"..PAGE_BREAK.."\n")
  announce("Pemisah halaman disisipkan. Saat ekspor PDF atau DOCX, penanda ini menjadi pemisah halaman.")
end
local function insertToc()
  if getText():find(TOC_MARKER,1,true) then
    announce("Penanda daftar isi sudah ada. Isinya akan diperbarui otomatis saat ekspor berdasarkan judul terbaru.")
    return
  end
  if not getText():find("^#+%s+",1) and not getText():find("\n#+%s+") then
    announce("Belum ada judul. Tambahkan Judul 1, Judul 2, atau Judul 3 terlebih dahulu.")
    return
  end
  insertText("\n"..TOC_MARKER.."\n")
  announce("Penanda daftar isi otomatis disisipkan. PDF akan menyusun daftar dari judul. DOCX menggunakan field daftar isi yang dapat diperbarui di Microsoft Word.")
end
local function documentStructure()
  local headings=0; local breaks=0
  for line in (getText().."\n"):gmatch("(.-)\n") do
    if line:match("^#+%s+.+") then headings=headings+1 end
    if line==PAGE_BREAK then breaks=breaks+1 end
  end
  announce("Struktur dokumen. "..headings.." judul, "..breaks.." pemisah halaman, "..(getText():find(TOC_MARKER,1,true) and "sudah memiliki penanda daftar isi" or "belum memiliki daftar isi"))
end
local root=LinearLayout(activity); root.setOrientation(1); root.setPadding(16,12,16,16); root.setBackgroundColor(Color.rgb(246,248,251))
local scroll=ScrollView(activity); scroll.setFillViewport(true)
local header=TextView(activity); header.setText("MY DOCUMENT STUDIO\nPengolah dokumen aksesibel | Versi 0.5.2"); header.setTextSize(20); header.setTypeface(Typeface.DEFAULT,Typeface.BOLD); header.setTextColor(Color.rgb(25,54,82)); header.setPadding(4,8,4,12); root.addView(header)
section(root,"Dokumen")
local titleLabel=TextView(activity); titleLabel.setText("Nama dokumen"); titleLabel.setTextSize(14); root.addView(titleLabel)
titleBox=EditText(activity); titleBox.setSingleLine(true); titleBox.setHint("Contoh: Laporan Kegiatan"); titleBox.setText(currentName); titleBox.setContentDescription("Nama dokumen"); root.addView(titleBox)
local fileActions=LinearLayout(activity); fileActions.setOrientation(1); root.addView(fileActions)
addButton(fileActions,"Dokumen baru",newDocument)
addButton(fileActions,"Buka dokumen",openDocument)
addButton(fileActions,"Simpan",saveCurrent)
addButton(fileActions,"Simpan sebagai...",saveAs)
section(root,"Pembaruan aplikasi")
local updateHint=TextView(activity)
updateHint.setText("Pemeriksaan dilakukan saat tool dibuka dan setiap 30 menit selama tool tetap aktif. Membutuhkan koneksi internet.")
updateHint.setTextSize(14); updateHint.setPadding(4,2,4,8); root.addView(updateHint)
local updateTools=LinearLayout(activity); updateTools.setOrientation(1); root.addView(updateTools)
addButton(updateTools,"Periksa pembaruan sekarang",function() checkForUpdates(true) end)
section(root,"Format berkas")
local formatLabel=TextView(activity); formatLabel.setText("Pilih format untuk penyimpanan"); formatLabel.setTextSize(14); root.addView(formatLabel)
formatSpinner=Spinner(activity); local adapter=ArrayAdapter(activity,android.R.layout.simple_spinner_item,formats); adapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item); formatSpinner.setAdapter(adapter); formatSpinner.setSelection(0); formatSpinner.setContentDescription("Format berkas untuk disimpan"); root.addView(formatSpinner)
local previousFormat="docx"
formatSpinner.setOnItemSelectedListener(luajava.createProxy("android.widget.AdapterView$OnItemSelectedListener",{
  onItemSelected=function(parent,view,position,id)
    local newFormat=formatCodes[position+1]
    if previousFormat~=newFormat and currentUri~=nil then
      currentUri=nil
      announce("Format berubah. Gunakan Simpan Sebagai untuk membuat berkas dengan format baru.")
    end
    previousFormat=newFormat
  end,
  onNothingSelected=function(parent) end
}))
section(root,"Pemulihan dan riwayat tulisan")
local recoveryHint=TextView(activity); recoveryHint.setText("Draf disimpan otomatis di penyimpanan lokal perangkat. Jika tools tertutup mendadak, draf terakhir dapat dipulihkan saat dibuka kembali."); recoveryHint.setTextSize(14); recoveryHint.setPadding(4,2,4,8); root.addView(recoveryHint)
local historyTools=LinearLayout(activity); historyTools.setOrientation(1); root.addView(historyTools)
addButton(historyTools,"Urungkan perubahan",undoEdit)
addButton(historyTools,"Ulangi perubahan",redoEdit)

section(root,"Navigasi dokumen")
local navTools=LinearLayout(activity); navTools.setOrientation(1); root.addView(navTools)
addButton(navTools,"Jelajahi judul dan lompat ke bagian",showOutline)

section(root,"Template tulisan")
local templateTools=LinearLayout(activity); templateTools.setOrientation(1); root.addView(templateTools)
addButton(templateTools,"Pilih template siap pakai",chooseTemplate)

section(root,"Editor dokumen")
local editorLabel=TextView(activity); editorLabel.setText("Isi dokumen"); editorLabel.setTextSize(14); root.addView(editorLabel)
editor=EditText(activity); editor.setGravity(Gravity.TOP); editor.setTextSize(18); editor.setHint("Mulai menulis di sini"); editor.setContentDescription("Editor dokumen. Ketik dan edit isi dokumen di sini"); editor.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES); editor.setMinLines(14); editor.setSingleLine(false); editor.setPadding(12,12,12,12); editor.setBackgroundColor(Color.WHITE)
local ep=LinearLayout.LayoutParams(-1,-2); ep.setMargins(0,4,0,4); root.addView(editor,ep)
section(root,"Judul bab dan subjudul")
local structure=LinearLayout(activity); structure.setOrientation(1); root.addView(structure)
addButton(structure,"Sisipkan Judul 1. Untuk judul bab utama",function() insertText("\n# ") end)
addButton(structure,"Sisipkan Judul 2. Untuk subjudul",function() insertText("\n## ") end)
addButton(structure,"Sisipkan Judul 3. Untuk subbagian",function() insertText("\n### ") end)
section(root,"Daftar dan pemisah halaman")
local layoutTools=LinearLayout(activity); layoutTools.setOrientation(1); root.addView(layoutTools)
addButton(layoutTools,"Sisipkan daftar berpoin",function() insertText("\n- ") end)
addButton(layoutTools,"Sisipkan daftar bernomor",function() insertText("\n1. ") end)
addButton(layoutTools,"Mulai halaman baru. Sisipkan pemisah halaman",insertPageBreak)
section(root,"Daftar isi otomatis")
local tocHint=TextView(activity); tocHint.setText("Daftar isi dibuat dari Judul 1, Judul 2, dan Judul 3. Jika judul berubah, sisipkan kembali daftar isi."); tocHint.setTextSize(14); tocHint.setPadding(4,2,4,8); root.addView(tocHint)
local tocTools=LinearLayout(activity); tocTools.setOrientation(1); root.addView(tocTools)
addButton(tocTools,"Sisipkan daftar isi otomatis",insertToc)
addButton(tocTools,"Periksa struktur dokumen",documentStructure)
section(root,"Alat penulisan")
local tools=LinearLayout(activity); tools.setOrientation(1); root.addView(tools)
addButton(tools,"Cari teks",findText); addButton(tools,"Ganti teks",replaceText)
countView=TextView(activity); countView.setTextSize(14); countView.setPadding(4,12,4,8); root.addView(countView)
statusView=TextView(activity); statusView.setText("Siap. Pilih format, lalu simpan dokumen."); statusView.setTextSize(14); statusView.setPadding(4,8,4,12); statusView.setContentDescription("Status dokumen"); root.addView(statusView)
titleBox.addTextChangedListener(luajava.createProxy("android.text.TextWatcher",{
  beforeTextChanged=function(s,a,c,f) end,
  onTextChanged=function(s,a,b,c) if editor~=nil and getText()~="" then saveDraft() end end,
  afterTextChanged=function(s) end
}))
editor.addTextChangedListener(luajava.createProxy("android.text.TextWatcher",{
  beforeTextChanged=function(s,a,c,f)
    if not historyApplying then pushHistory(undoStack,tostring(s)); redoStack={} end
  end,
  onTextChanged=function(s,a,b,c)
    if not suppressDirty and not historyApplying then dirty=true end
    updateCount()
    if not historyApplying then saveDraft() end
  end,
  afterTextChanged=function(s) end
}))
scroll.addView(root); activity.setContentView(scroll); updateCount()
local savedDraft=tostring(draftPrefs.getString("content",""))
if savedDraft~="" then
  AlertDialog.Builder(activity).setTitle("Draf otomatis ditemukan")
    .setMessage("Ada tulisan yang tersimpan otomatis dari sesi sebelumnya. Apakah ingin memulihkannya?")
    .setPositiveButton("Pulihkan draf",function()
      currentUri=nil; currentName=tostring(draftPrefs.getString("title","Draf dipulihkan")); titleBox.setText(currentName)
      historyApplying=true; editor.setText(savedDraft); historyApplying=false; resetHistory(); dirty=true; updateCount(); announce("Draf terakhir berhasil dipulihkan")
    end)
    .setNegativeButton("Abaikan draf",function() clearDraft() end).show()
end
checkForUpdates(false)
local updateHandler = Handler(Looper.getMainLooper())
local updatePoller
updatePoller = luajava.createProxy("java.lang.Runnable", {
  run = function()
    checkForUpdates(false)
    updateHandler.postDelayed(updatePoller, AUTO_CHECK_INTERVAL)
  end
})
updateHandler.postDelayed(updatePoller, AUTO_CHECK_INTERVAL)
announce("My Document Studio versi 0.5.2 siap. Template kini menggunakan kotak edit terpisah dan kosong.")
