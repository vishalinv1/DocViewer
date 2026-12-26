package com.docviewer.docviewer

import android.util.Xml
import org.apache.poi.EncryptedDocumentException
import org.apache.poi.hssf.record.crypto.Biff8EncryptionKey
import org.apache.poi.hslf.usermodel.HSLFSlideShowImpl
import org.apache.poi.hssf.usermodel.HSSFWorkbook
import org.apache.poi.hwpf.HWPFDocument
import org.apache.poi.hwpf.extractor.WordExtractor
import org.apache.poi.poifs.filesystem.POIFSFileSystem
import org.apache.poi.ss.usermodel.CellType
import org.apache.poi.ss.usermodel.DataFormatter
import org.xmlpull.v1.XmlPullParser
import java.io.ByteArrayOutputStream
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.zip.ZipFile

// Extracts text from Word files and tables from Excel files.
object OfficeReader {

    private const val MAX_ROWS = 65536

    fun read(path: String, password: String?): Map<String, Any> {
        val file = File(path)
        val extension = file.extension.lowercase()

        // Newer formats are unlocked into a temporary copy first.
        if (extension in listOf("docx", "xlsx", "xlsm", "pptx") && OfficeCrypto.isLocked(file)) {
            if (password == null) throw PasswordException(false)
            val unlocked = File.createTempFile("unlocked_", ".$extension", file.parentFile)
            try {
                OfficeCrypto.decrypt(file, password, unlocked)
                return content(unlocked.path)
            } finally {
                unlocked.delete()
            }
        }

        // Old .doc and .xls files are unlocked by the library itself.
        Biff8EncryptionKey.setCurrentUserPassword(password)
        try {
            return content(path)
        } catch (e: EncryptedDocumentException) {
            throw PasswordException(password != null)
        } finally {
            Biff8EncryptionKey.setCurrentUserPassword(null)
        }
    }

    private fun content(path: String): Map<String, Any> = when (File(path).extension.lowercase()) {
        "docx" -> ZipFile(path).use { mapOf("paragraphs" to docx(it)) }
        "doc" -> mapOf("paragraphs" to doc(path))
        "xlsx", "xlsm" -> ZipFile(path).use { mapOf("sheets" to xlsx(it)) }
        "xls" -> mapOf("sheets" to xls(path))
        "pptx" -> ZipFile(path).use { mapOf("paragraphs" to pptx(it)) }
        "ppt" -> mapOf("paragraphs" to ppt(path))
        else -> throw Exception("Unsupported file type")
    }

    // Walks through one XML file inside a DOCX or XLSX archive.
    private fun parse(
        zip: ZipFile,
        name: String,
        onStart: (XmlPullParser) -> Unit,
        onText: (String) -> Unit = {},
        onEnd: (String) -> Unit = {}
    ) {
        val entry = zip.getEntry(name) ?: return
        zip.getInputStream(entry).use { input ->
            val parser = Xml.newPullParser()
            parser.setInput(input, null)
            while (parser.next() != XmlPullParser.END_DOCUMENT) {
                when (parser.eventType) {
                    XmlPullParser.START_TAG -> onStart(parser)
                    XmlPullParser.TEXT -> onText(parser.text)
                    XmlPullParser.END_TAG -> onEnd(parser.name)
                }
            }
        }
    }

    private fun XmlPullParser.attr(name: String): String? =
        (0 until attributeCount)
            .firstOrNull { getAttributeName(it) == name }
            ?.let { getAttributeValue(it) }

    private fun docx(zip: ZipFile): List<String> {
        val paragraphs = mutableListOf<String>()
        val current = StringBuilder()
        var inText = false

        parse(
            zip, "word/document.xml",
            onStart = {
                when (it.name) {
                    "t" -> inText = true
                    "tab" -> current.append('\t')
                    "br" -> current.append('\n')
                }
            },
            onText = { if (inText) current.append(it) },
            onEnd = {
                if (it == "t") inText = false
                if (it == "p") {
                    paragraphs.add(current.toString())
                    current.clear()
                }
            }
        )
        return paragraphs
    }

    private fun pptx(zip: ZipFile): List<String> {
        val targets = mutableMapOf<String, String>()
        parse(zip, "ppt/_rels/presentation.xml.rels", onStart = {
            if (it.name == "Relationship") {
                val target = it.attr("Target")!!.removePrefix("/").removePrefix("ppt/")
                targets[it.attr("Id")!!] = "ppt/$target"
            }
        })

        // Slide order comes from the presentation, not the file names.
        val slides = mutableListOf<String>()
        parse(zip, "ppt/presentation.xml", onStart = {
            if (it.name == "sldId") {
                val id = it.getAttributeValue(
                    "http://schemas.openxmlformats.org/officeDocument/2006/relationships",
                    "id"
                )
                targets[id]?.let(slides::add)
            }
        })

        val result = mutableListOf<String>()
        slides.forEachIndexed { index, path ->
            result.add("— Slide ${index + 1} —")
            val line = StringBuilder()
            var inText = false

            parse(
                zip, path,
                onStart = { if (it.name == "t") inText = true },
                onText = { if (inText) line.append(it) },
                onEnd = {
                    if (it == "t") inText = false
                    if (it == "p" && line.isNotBlank()) {
                        result.add(line.toString())
                        line.clear()
                    }
                }
            )
        }
        return result
    }

    // Reads only the text records of an old .ppt file.
    private fun ppt(path: String): List<String> {
        val data = File(path).inputStream().use { input ->
            POIFSFileSystem(input).use { fs ->
                val user = fs.createDocumentInputStream("Current User").use { it.readBytes() }
                // This marker means the presentation is encrypted.
                if (user.size > 15 && user[12] == 0xDF.toByte() && user[13] == 0xC4.toByte()) {
                    // The library decrypts each record with the password set in read().
                    val plain = ByteArrayOutputStream()
                    HSLFSlideShowImpl(fs).use { show ->
                        show.records.forEach { it.writeOut(plain) }
                    }
                    plain.toByteArray()
                } else {
                    fs.createDocumentInputStream("PowerPoint Document").use { it.readBytes() }
                }
            }
        }

        fun number(at: Int, size: Int): Int =
            (0 until size).fold(0) { n, i ->
                n or ((data[at + i].toInt() and 0xFF) shl (8 * i))
            }

        // Titles and body text are kept in one list, other text boxes per slide.
        val outline = mutableListOf<MutableList<String>>()
        val boxes = mutableListOf<MutableList<String>>()

        fun walk(start: Int, end: Int, target: MutableList<MutableList<String>>?) {
            var at = start
            while (at + 8 <= end) {
                val header = number(at, 2)
                val type = number(at + 2, 2)
                val length = number(at + 4, 4)
                val body = at + 8
                if (length < 0 || length > end - body) return

                var next = target
                if (type == 4080 && header shr 4 == 0) next = outline
                if (type == 1006) {
                    boxes.add(mutableListOf())
                    next = boxes
                }
                if (type == 1011 && target === outline) outline.add(mutableListOf())

                if (header and 0xF == 0xF) {
                    walk(body, body + length, next)
                } else if (type == 4000 || type == 4008) {
                    val charset = if (type == 4000) Charsets.UTF_16LE else Charsets.ISO_8859_1
                    target?.lastOrNull()?.addAll(
                        String(data, body, length, charset)
                            .split('\r', '\u000B')
                            .filter { it.isNotBlank() }
                    )
                }
                at = body + length
            }
        }
        walk(0, data.size, null)

        return (0 until maxOf(outline.size, boxes.size)).flatMap { i ->
            listOf("— Slide ${i + 1} —") +
                    outline.getOrElse(i) { mutableListOf<String>() } +
                    boxes.getOrElse(i) { mutableListOf<String>() }
        }
    }

    private fun doc(path: String): List<String> =
        File(path).inputStream().use { input ->
            WordExtractor(HWPFDocument(input)).paragraphText.map {
                WordExtractor.stripFields(it).replace("\u0007", "").trimEnd()
            }
        }

    private fun xlsx(zip: ZipFile): List<Map<String, Any>> {
        // Text used by cells is stored once in a shared list.
        val shared = mutableListOf<String>()
        val text = StringBuilder()
        var inText = false
        parse(
            zip, "xl/sharedStrings.xml",
            onStart = { if (it.name == "t") inText = true },
            onText = { if (inText) text.append(it) },
            onEnd = {
                if (it == "t") inText = false
                if (it == "si") {
                    shared.add(text.toString())
                    text.clear()
                }
            }
        )

        // Find which cell styles are dates.
        val customDates = mutableSetOf<Int>()
        val dateStyles = mutableListOf<Boolean>()
        var inCellStyles = false
        parse(
            zip, "xl/styles.xml",
            onStart = {
                if (it.name == "numFmt") {
                    val code = (it.attr("formatCode") ?: "")
                        .replace(Regex("\"[^\"]*\"|\\[[^\\]]*]"), "")
                    if (code.any { c -> c in "ydYD" }) {
                        it.attr("numFmtId")?.toInt()?.let(customDates::add)
                    }
                }
                if (it.name == "cellXfs") inCellStyles = true
                if (it.name == "xf" && inCellStyles) {
                    val id = it.attr("numFmtId")?.toInt() ?: 0
                    dateStyles.add(id in 14..17 || id == 22 || id in customDates)
                }
            },
            onEnd = { if (it == "cellXfs") inCellStyles = false }
        )

        val targets = mutableMapOf<String, String>()
        parse(zip, "xl/_rels/workbook.xml.rels", onStart = {
            if (it.name == "Relationship") {
                val target = it.attr("Target")!!.removePrefix("/").removePrefix("xl/")
                targets[it.attr("Id")!!] = "xl/$target"
            }
        })

        val sheets = mutableListOf<Pair<String, String>>()
        parse(zip, "xl/workbook.xml", onStart = {
            if (it.name == "sheet") {
                targets[it.attr("id")]?.let { path -> sheets.add(it.attr("name")!! to path) }
            }
        })

        val dateFormat = SimpleDateFormat("yyyy-MM-dd", Locale.US)
        dateFormat.timeZone = TimeZone.getTimeZone("UTC")

        return sheets.map { (name, path) ->
            val rows = mutableListOf<List<String>>()
            var row = mutableListOf<String>()
            val value = StringBuilder()
            var column = 0
            var type = ""
            var style = 0
            var inValue = false
            val merges = mutableListOf<List<Int>>()
            val widths = mutableListOf<Double>()

            parse(
                zip, path,
                onStart = {
                    when (it.name) {
                        "col" -> {
                            val first = it.attr("min")?.toInt() ?: 1
                            val last = (it.attr("max")?.toInt() ?: first).coerceAtMost(500)
                            val width = (it.attr("width")?.toDouble() ?: 0.0) * 7.5
                            for (i in first..last) {
                                while (widths.size < i) widths.add(0.0)
                                widths[i - 1] = width
                            }
                        }
                        // Excel leaves out empty rows, so add them back.
                        "row" -> {
                            val number = it.attr("r")?.toInt() ?: (rows.size + 1)
                            while (rows.size < minOf(number - 1, MAX_ROWS)) rows.add(emptyList())
                        }
                        "mergeCell" -> {
                            val ends = (it.attr("ref") ?: "").split(":")
                            if (ends.size == 2) {
                                val (top, left) = position(ends[0])
                                val (bottom, right) = position(ends[1])
                                merges.add(listOf(top, left, bottom, right))
                            }
                        }
                        "c" -> {
                            val letters = it.attr("r")?.takeWhile { c -> c.isLetter() }
                            column = letters?.fold(0) { n, c -> n * 26 + (c - 'A' + 1) }
                                ?.minus(1) ?: row.size
                            type = it.attr("t") ?: ""
                            style = it.attr("s")?.toInt() ?: 0
                            value.clear()
                        }
                        "v", "t" -> inValue = true
                    }
                },
                onText = { if (inValue) value.append(it) },
                onEnd = {
                    when (it) {
                        "v", "t" -> inValue = false
                        "c" -> if (value.isNotEmpty()) {
                            var cell = value.toString()
                            if (type == "s") {
                                cell = shared.getOrElse(cell.toInt()) { "" }
                            } else if (type == "" && dateStyles.getOrElse(style) { false }) {
                                cell.toDoubleOrNull()?.let { days ->
                                    val millis = ((days - 25569) * 86400000).toLong()
                                    cell = dateFormat.format(Date(millis))
                                }
                            }
                            while (row.size < column) row.add("")
                            row.add(cell)
                        }
                        "row" -> {
                            if (rows.size < MAX_ROWS) rows.add(row)
                            row = mutableListOf()
                        }
                    }
                }
            )
            while (rows.isNotEmpty() && rows.last().isEmpty()) rows.removeAt(rows.lastIndex)
            mapOf("name" to name, "rows" to rows, "merges" to merges, "widths" to widths)
        }
    }

    // "C8" -> row 7, column 2 (both counted from 0).
    private fun position(cell: String): Pair<Int, Int> {
        val letters = cell.takeWhile { it.isLetter() }
        val column = letters.fold(0) { n, c -> n * 26 + (c - 'A' + 1) } - 1
        return (cell.drop(letters.length).toInt() - 1) to column
    }

    private fun xls(path: String): List<Map<String, Any>> =
        File(path).inputStream().use { input ->
            HSSFWorkbook(input).use { book ->
                val formatter = DataFormatter()

                (0 until book.numberOfSheets).map { index ->
                    val sheet = book.getSheetAt(index)
                    val count = minOf(sheet.lastRowNum + 1, MAX_ROWS)
                    var columns = 0
                    val rows = (0 until count).map { r ->
                        val row = sheet.getRow(r)
                        val last = row?.lastCellNum?.toInt()?.coerceAtLeast(0) ?: 0
                        columns = maxOf(columns, last)
                        (0 until last).map { i ->
                            val cell = row?.getCell(i)
                            when {
                                cell == null -> ""
                                cell.cellType != CellType.FORMULA ->
                                    formatter.formatCellValue(cell)
                                // Show the saved result of a formula.
                                cell.cachedFormulaResultType == CellType.NUMERIC ->
                                    cell.numericCellValue.toString().removeSuffix(".0")
                                cell.cachedFormulaResultType == CellType.STRING ->
                                    cell.stringCellValue
                                else -> ""
                            }
                        }
                    }
                    val merges = sheet.mergedRegions.map {
                        listOf(it.firstRow, it.firstColumn, it.lastRow, it.lastColumn)
                    }
                    // Excel measures width in 1/256ths of a character.
                    val widths = (0 until columns).map { sheet.getColumnWidth(it) / 256.0 * 7.5 }
                    mapOf(
                        "name" to sheet.sheetName,
                        "rows" to rows,
                        "merges" to merges,
                        "widths" to widths
                    )
                }
            }
        }
}