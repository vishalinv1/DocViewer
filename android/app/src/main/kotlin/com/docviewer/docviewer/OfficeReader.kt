package com.docviewer.docviewer

import android.util.Xml
import org.apache.poi.hssf.usermodel.HSSFWorkbook
import org.apache.poi.hwpf.HWPFDocument
import org.apache.poi.hwpf.extractor.WordExtractor
import org.apache.poi.ss.usermodel.CellType
import org.apache.poi.ss.usermodel.DataFormatter
import org.xmlpull.v1.XmlPullParser
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.zip.ZipFile

// Extracts text from Word files and tables from Excel files.
object OfficeReader {

    private const val MAX_ROWS = 5000

    fun read(path: String): Map<String, Any> = when (File(path).extension.lowercase()) {
        "docx" -> ZipFile(path).use { mapOf("paragraphs" to docx(it)) }
        "doc" -> mapOf("paragraphs" to doc(path))
        "xlsx", "xlsm" -> ZipFile(path).use { mapOf("sheets" to xlsx(it)) }
        "xls" -> mapOf("sheets" to xls(path))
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

            parse(
                zip, path,
                onStart = {
                    when (it.name) {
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
                            if (row.isNotEmpty() && rows.size < MAX_ROWS) rows.add(row)
                            row = mutableListOf()
                        }
                    }
                }
            )
            mapOf("name" to name, "rows" to rows)
        }
    }

    private fun xls(path: String): List<Map<String, Any>> =
        File(path).inputStream().use { input ->
            HSSFWorkbook(input).use { book ->
                val formatter = DataFormatter()

                (0 until book.numberOfSheets).map { index ->
                    val sheet = book.getSheetAt(index)
                    val rows = sheet.take(MAX_ROWS).map { row ->
                        (0 until row.lastCellNum.toInt().coerceAtLeast(0)).map { i ->
                            val cell = row.getCell(i)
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
                    mapOf("name" to sheet.sheetName, "rows" to rows)
                }
            }
        }
}