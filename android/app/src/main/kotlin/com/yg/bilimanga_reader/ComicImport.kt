package com.yg.bilimanga_reader

import android.app.Activity
import android.content.Intent
import android.graphics.BitmapFactory
import android.icu.text.Collator
import android.icu.text.RuleBasedCollator
import android.net.Uri
import android.provider.DocumentsContract as Docs
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import java.util.UUID
import java.security.MessageDigest
import android.util.Xml
import org.xmlpull.v1.XmlPullParser
import java.util.zip.ZipFile
import kotlin.concurrent.thread
import me.zhanghai.android.libarchive.Archive
import me.zhanghai.android.libarchive.ArchiveEntry
import org.json.JSONArray
import org.json.JSONObject

/** The system picker owns access. No external filenames are used as output paths. */
class ComicImport(private val activity: Activity) {
    companion object {
        const val REQUEST = 5317
        private val formats = setOf("zip", "cbz", "rar", "cbr", "7z", "cb7")
        private val pictures = setOf("jpg", "jpeg", "png", "webp", "gif", "bmp")
        private val chapter = Regex("""(?i)(?:第\s*[零〇一二三四五六七八九十百千两兩\d.]+\s*[话話回卷章集冊册]|(?<![a-z])(?:ch(?:apter)?|vol(?:ume)?)[ ._-]*\d+(?:\.\d+)?)""")
        private val separators = " ._-–—【】[]()（）".toCharArray()
    }
    private class Failure(message: String): Exception(message)
    private data class Source(val uri: Uri, val name: String, val folder: Boolean) {
        val stem = (if (folder) name else name.substringBeforeLast('.')).trim()
        val marker = chapter.find(stem)
        val series = marker?.let { stem.substring(0, it.range.first).trim(*separators) }.orEmpty()
    }
    private data class Page(val path: String, val file: File, val digest: ByteArray)
    private val resolver get() = activity.contentResolver
    private val order = (Collator.getInstance(java.util.Locale.ROOT) as RuleBasedCollator).apply {
        numericCollation = true
    }
    private var pending: MethodChannel.Result? = null
    private var mode = ""
    private var channel: MethodChannel? = null
    fun attach(value: MethodChannel) {
        channel = value
        value.setMethodCallHandler { call, result ->
            if (call.method !in listOf("archive","folder","batch")) result.notImplemented()
            else if (pending != null) result.error("busy","匯入中",null)
            else {
                mode = call.method
                pending = result
                val intent = if (mode != "archive") Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    else Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true)
                    }
                try {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQUEST)
                } catch (_: Exception) {
                    pending = null
                    result.error("picker","無法開啟系統檔案選擇器",null)
                }
            }
        }
    }

    fun receive(intent: Intent?) {
        val result = pending ?: return
        val uris = linkedSetOf<Uri>()
        intent?.data?.let(uris::add)
        intent?.clipData?.let { clip ->
            for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let(uris::add)
        }
        if (uris.isEmpty()) {
            pending = null
            return result.success(null)
        }
        thread(name="local-comic-import") {
            val outcome = runCatching { runBatch(uris) }
            activity.runOnUiThread {
                pending = null
                outcome.fold({ result.success(it) }, {
                    result.error("import", reason(it), null)
                })
            }
        }
    }
    private fun reason(t: Throwable) = (t as? Failure)?.message
        ?: "讀取失敗，請檢查格式、加密狀態及可用空間"

    private fun children(parent: Uri, action: (Source) -> Unit) {
        val uri = Docs.buildChildDocumentsUriUsingTree(parent, Docs.getDocumentId(parent))
        val columns = arrayOf(Docs.Document.COLUMN_DOCUMENT_ID, Docs.Document.COLUMN_DISPLAY_NAME,
            Docs.Document.COLUMN_MIME_TYPE)
        resolver.query(uri,columns,null,null,null)?.use { cursor ->
            while (cursor.moveToNext()) {
                val name = cursor.getString(1) ?: continue
                if (name.startsWith(".") || name == "__MACOSX") continue
                action(Source(Docs.buildDocumentUriUsingTree(parent,cursor.getString(0)),name,
                    cursor.getString(2) == Docs.Document.MIME_TYPE_DIR))
            }
        } ?: throw Failure("無法讀取資料夾")
    }

    private fun runBatch(uris: Set<Uri>): Map<String, Any> {
        val sources = mutableListOf<Source>()
        val errors = mutableListOf<String>()
        for (uri in uris) {
            val folder = mode != "archive"
            val doc = if (folder) Docs.buildDocumentUriUsingTree(uri,Docs.getTreeDocumentId(uri)) else uri
            if (mode == "batch") {
                children(doc) {
                    if (it.folder || it.name.substringAfterLast('.').lowercase() in formats) sources.add(it)
                }
            } else {
                val name = runCatching {
                    resolver.query(doc,arrayOf(OpenableColumns.DISPLAY_NAME),null,null,null)
                        ?.use { if (it.moveToFirst()) it.getString(0) else null }
                }.getOrNull()
                if (name == null) errors.add("無法讀取檔案名稱")
                else sources.add(Source(doc,name,folder))
            }
        }
        if (sources.isEmpty() && errors.isEmpty()) throw Failure("找不到書籍，單本圖片請選「資料夾」")
        var done = 0
        var books = 0
        var duplicates = 0
        val groups = sources.groupBy { it.series.takeIf(String::isNotEmpty) ?: it.uri.toString() }
        for (items in groups.values) {
            val sorted = items.sortedWith { a,b -> order.compare(a.name,b.name) }
            // Ambiguous duplicate chapter numbers are separate books.
            val batches = if (sorted.distinctBy { it.marker?.value }.size == items.size)
                listOf(sorted) else sorted.map { listOf(it) }
            for (batch in batches) {
                val book = Book()
                try {
                    for (src in batch) {
                        val progress = mapOf("current" to ++done,"total" to sources.size,"name" to src.name)
                        activity.runOnUiThread { channel?.invokeMethod("progress",progress) }
                        try {
                            book.add(src, batch.size > 1)
                        } catch (e: Exception) {
                            errors.add(src.name + " · " + reason(e))
                        }
                    }
                    if (book.commit(batch)) books++ else if (book.pages.isNotEmpty()) duplicates++
                } catch (e: Exception) {
                    errors.add(batch.first().name + " · " + reason(e))
                } finally { book.close() }
            }
        }
        return mapOf("books" to books, "errors" to errors, "duplicates" to duplicates)
    }

    private inner class Book {
        val root = File(activity.filesDir,"local_books").apply { mkdirs() }
        val id = UUID.randomUUID().toString()
        val dir = File(root,".stage-$id").apply { check(mkdir()) }
        val archive = File(dir,"archive.tmp")
        val pages = mutableListOf<Page>()
        val buffer = ByteArray(65536)
        var metadataTitle: String? = null
        var total = 0L
        var visited = 0
        val limit = minOf(4L shl 30,root.usableSpace-(128L shl 20))
        fun close() { if (dir.exists()) dir.deleteRecursively() }
        fun visit() { if (++visited > 30000) throw Failure("檔案過多，請分卷匯入") }
        fun source(uri:Uri) = resolver.openInputStream(uri) ?: throw Failure("無法讀取來源")
        fun image(name:String) = name.substringAfterLast('.',"").lowercase() in pictures &&
            name.split('/','\\').none { it.startsWith(".") || it == "__MACOSX" }

        // Metadata is optional. Ignore oversized XML and do not process DTDs.
        fun metadata(next: () -> Int) {
            val bytes = java.io.ByteArrayOutputStream()
            while (true) {
                val n = next()
                if (n <= 0) break
                if (bytes.size() + n > 262144) return
                bytes.write(buffer,0,n)
            }
            runCatching {
                val parser = Xml.newPullParser()
                parser.setFeature(XmlPullParser.FEATURE_PROCESS_DOCDECL, false)
                parser.setInput(bytes.toByteArray().inputStream(),null)
                var series = ""
                var number = ""
                var title = ""
                while (parser.next() != XmlPullParser.END_DOCUMENT) {
                    if (parser.eventType != XmlPullParser.START_TAG || parser.depth != 2) continue
                    when (parser.name) {
                        "Series" -> series = parser.nextText().trim().take(120)
                        "Number" -> number = parser.nextText().trim().take(20)
                        "Title" -> title = parser.nextText().trim().take(120)
                    }
                }
                metadataTitle = when {
                    series.isNotEmpty() && number.isNotEmpty() -> "$series #$number"
                    series.isNotEmpty() -> series
                    else -> title.ifBlank { null }
                }
            }
        }

        fun transfer(target: File, cap: Long, digest: MessageDigest? = null, next: () -> Int) {
            var size = 0L
            target.outputStream().use { out ->
                while (true) {
                    val n = next()
                    if (n <= 0) break
                    size += n
                    total += n
                    if (total > limit || size > cap) throw Failure("空間不足或檔案過大，請分卷匯入")
                    digest?.update(buffer,0,n)
                    out.write(buffer,0,n)
                }
            }
        }

        fun save(path: String, next: () -> Int) {
            if (pages.size >= 15000) throw Failure("圖片過多，請分卷匯入")
            val target = File(dir,"p${pages.size}")
            val hash = MessageDigest.getInstance("SHA-256")
            transfer(target,64L shl 20,hash,next)
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds=true }
            BitmapFactory.decodeFile(target.path,bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) { target.delete(); return }
            if (bounds.outWidth.toLong()*bounds.outHeight > 80000000L) throw Failure("單頁解析度過高")
            pages.add(Page(path.replace('\\','/').trim('/'),target,hash.digest()))
        }

        fun walk(parent: Uri, prefix: String, depth: Int) {
            if (depth > 24) throw Failure("資料夾層級過深")
            children(parent) { child ->
                visit()
                if (child.folder) walk(child.uri,prefix+child.name+"/",depth+1)
                else if (depth == 0 && child.name.equals("ComicInfo.xml",true))
                    source(child.uri).use { metadata { it.read(buffer) } }
                else if (image(child.name)) source(child.uri).use { stream ->
                    save(prefix+child.name) { stream.read(buffer) }
                }
            }
        }

        fun nativeArchive(prefix: String, seven: Boolean) {
            val reader = Archive.readNew()
            try {
                Archive.setCharset(reader,"UTF-8".toByteArray())
                if (seven) Archive.readSupportFormat7zip(reader) else {
                    Archive.readSupportFormatRar(reader)
                    Archive.readSupportFormatRar5(reader)
                }
                Archive.readOpenFileName(reader,archive.path.toByteArray(),65536L)
                val block = ByteBuffer.allocateDirect(buffer.size)
                while (true) {
                    val entry = Archive.readNextHeader(reader)
                    if (entry == 0L) break
                    visit()
                    if (ArchiveEntry.isEncrypted(entry)) throw Failure("不支援加密壓縮檔")
                    val path = ArchiveEntry.pathnameUtf8(entry)
                        ?: ArchiveEntry.pathname(entry)?.toString(Charsets.UTF_8).orEmpty()
                    val info = path.substringAfterLast('/').equals("ComicInfo.xml",true)
                    if (ArchiveEntry.filetype(entry) != ArchiveEntry.AE_IFREG || (!image(path) && !info)) {
                        Archive.readDataSkip(reader)
                        continue
                    }
                    val nextBlock = {
                        block.clear()
                        Archive.readData(reader,block)
                        val count = block.position()
                        block.flip()
                        block.get(buffer,0,count)
                        count
                    }
                    if (info) metadata(nextBlock) else save(prefix+path,nextBlock)
                }
            } finally { Archive.readFree(reader) }
        }

        fun add(src: Source, grouped: Boolean) {
            val first = pages.size
            val prefix = if (grouped) src.stem.substring(src.marker!!.range.first)+"/" else ""
            try {
                if (src.folder) walk(src.uri,prefix,0)
                else {
                    val format = src.name.substringAfterLast('.').lowercase()
                    if (format !in formats) throw Failure("不支援此格式")
                    source(src.uri).use { transfer(archive,2L shl 30) { it.read(buffer) } }
                    if (format in listOf("zip","cbz")) {
                        ZipFile(archive).use { zip ->
                            for (entry in zip.entries()) {
                                visit()
                                if (entry.name.substringAfterLast('/').equals("ComicInfo.xml",true)) {
                                    zip.getInputStream(entry).use { metadata { it.read(buffer) } }
                                } else if (!entry.isDirectory && image(entry.name)) zip.getInputStream(entry).use {
                                    save(prefix+entry.name) { it.read(buffer) }
                                }
                            }
                        }
                    } else nativeArchive(prefix,format == "7z" || format == "cb7")
                }
                if (first == pages.size) throw Failure("找不到可閱讀的圖片")
            } catch (e: Exception) {
                File(dir,"p"+pages.size).delete()
                while (pages.size > first) pages.removeAt(pages.lastIndex).file.delete()
                throw e
            } finally {
                if (archive.exists()) {
                    val bytes = archive.length()
                    if (archive.delete()) total -= bytes
                }
            }
        }

        fun commit(batch: List<Source>): Boolean {
            if (pages.isEmpty()) return false
            val first = batch.first()
            val roots = pages.map { it.path.substringBefore('/',"") }.distinct()
            val wrapper = roots.singleOrNull()?.takeIf {
                batch.size == 1 && it.isNotBlank() && !chapter.containsMatchIn(it) &&
                    !it.all(Char::isDigit) && it.lowercase() !in listOf("images","image","pages","scans","jpg","png")
            }
            val title = when {
                batch.size > 1 -> first.series
                metadataTitle != null -> metadataTitle!!
                first.series.isNotBlank() -> first.stem
                wrapper != null && !first.folder -> wrapper
                else -> first.stem
            }.ifBlank { "本地漫畫" }
            val ordered = pages.map { page ->
                val relative = if (wrapper == null) page.path else page.path.substringAfter('/')
                val parent = relative.substringBeforeLast('/',"")
                val leaf = relative.substringAfterLast('/').substringBeforeLast('.')
                val tag = chapter.find(leaf)?.value
                val label = when {
                    parent.isNotEmpty() -> parent.replace("/", " · ")
                    tag != null -> tag
                    else -> ""
                }
                Triple(label, relative, page.file)
            }.sortedWith { a,b ->
                val group = order.compare(a.first,b.first)
                if (group != 0) group else order.compare(a.second,b.second)
            }
            // Derive a stable key from the ordered page contents and table of contents.
            val hash = MessageDigest.getInstance("SHA-256")
            hash.update(title.toByteArray())
            val pageHashes = pages.associate { it.file to it.digest }
            ordered.forEach { hash.update(pageHashes.getValue(it.third)) }
            val chapters = JSONArray()
            var last: String? = null
            ordered.forEachIndexed { index, (label,_,file) ->
                check(file.renameTo(File(dir,"$index.img")))
                if (label != last) {
                    chapters.put(JSONObject().put("title",label.ifBlank {
                        if (ordered.last().first.isEmpty()) first.marker?.value ?: "正文" else "卷首"
                    }.take(160)).put("start",index))
                    last = label
                }
            }
            hash.update(chapters.toString().toByteArray())
            val key = ByteBuffer.wrap(hash.digest())
            val destination = File(root,UUID(key.long,key.long).toString())
            if (File(destination,"book.json").isFile) return false
            File(dir,"book.json").writeText(JSONObject().put("title",title).put("count",pages.size)
                .put("created",System.currentTimeMillis()).put("chapters",chapters).toString())
            check(dir.renameTo(destination))
            return true
        }
    }
}
