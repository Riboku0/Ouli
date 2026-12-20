package com.example.project

import android.graphics.*
import android.graphics.pdf.PdfDocument
import android.text.*
import android.text.style.*
import android.text.style.ImageSpan
import com.example.project.WordXml.Node
import java.io.File
import java.util.zip.ZipFile
import kotlin.math.*

/** Word measurements are in twips. Draw at native PDF point scale so text extraction keeps glyph spacing. */
internal class WordReader private constructor(private val pdf: PdfDocument) {
    companion object {
        fun convert(source: File) {
            val dest = File(source.path + ".partial.pdf")
            val pdf = PdfDocument()
            val writer = WordReader(pdf)
            try {
                try {
                    when (source.extension.lowercase()) {
                        "docx" -> ZipFile(source).use { writer.read(it) }
                        "doc" -> {
                            require(source.length() in 1..12_582_912L)
                            LegacyWord(source).paragraphs { node, breakAfter ->
                                writer.draw(writer.paragraph(node, writer.width))
                                if (breakAfter) writer.finish()
                            }
                        }
                        else -> error("Unknown file type")
                    }
                    require(writer.content)
                } finally {
                    writer.finish()
                }
                dest.outputStream().buffered().use { pdf.writeTo(it) }
            } finally {
                pdf.close()
            }
        }
    }

    private var current: PdfDocument.Page? = null
    private var number = 0
    private var content = false
    private var pageWidth = 595
    private var pageHeight = 842
    private var left = 44
    private var right = 44
    private var top = 44
    private var bottom = 44
    private val width get() = pageWidth - left - right
    private val end get() = pageHeight - bottom
    private var y = top
    private var background = Color.WHITE
    private lateinit var zip: ZipFile
    private lateinit var xml: WordXml
    private val styles = mutableMapOf<String, Node>()
    private val defaults = mutableMapOf<String, Node>()
    private val theme = mutableMapOf<String, Int>()
    private val relations = mutableMapOf<String, String>()
    private val lists = mutableMapOf<String, Node>()
    private val counts = mutableMapOf<String, Int>()
    private var pixels = 0L
    private var header: String? = null
    private var footer: String? = null
    private var headerGap = 36
    private var footerGap = 36
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG)

    private fun page(): Canvas {
        current?.let { return it.canvas }
        require(++number <= 600)
        val next = pdf.startPage(PdfDocument.PageInfo.Builder(pageWidth, pageHeight, number).create())
        current = next
        return next.canvas.apply {
            drawColor(background)
            fun margin(file: String?, above: Boolean) {
                if (file == null) return
                var offset = if (above) headerGap else pageHeight - footerGap
                xml.scan(file, "p") { node ->
                    val block = paragraph(node, width, true)
                    val h = block.lines.height
                    if (!above) offset -= h
                    save()
                    translate((left + block.x).toFloat(), offset.toFloat())
                    block.lines.draw(this)
                    restore()
                    if (above) offset += h
                }
            }
            margin(header, true)
            margin(footer, false)
        }
    }

    private fun finish() {
        current?.let { pdf.finishPage(it) }
        current = null
        y = top
    }

    private fun hex(value: String?): Int? {
        if (value == null || value == "auto" || value == "none") return null
        if (value.length == 6) value.toIntOrNull(16)?.let { return it or Color.BLACK }
        return when (value) {
            "yellow" -> Color.YELLOW
            "green" -> Color.GREEN
            "cyan" -> Color.CYAN
            "magenta" -> Color.MAGENTA
            "darkYellow" -> 0xff808000.toInt()
            "lightGray" -> Color.LTGRAY
            else -> runCatching { Color.parseColor(value) }.getOrNull()
        }
    }

    private fun color(node: Node?, key: String = "val"): Int? {
        if (node == null) return null
        val themed = theme[node.attr(if (key == "fill") "themeFill" else "themeColor")]
        return hex(node.attr(key)) ?: themed
    }

    private fun read(file: ZipFile) {
        zip = file
        xml = WordXml(file)
        xml.scan("_rels/document.xml.rels", "Relationship") { r ->
            val target = r.attr("Target") ?: return@scan
            if (r.attr("TargetMode") != "External" && !target.contains("..")) {
                relations[r.attr("Id") ?: return@scan] = target.removePrefix("/word/")
            }
        }
        xml.scan("theme/theme1.xml", "clrScheme") { scheme ->
            for (part in scheme.children) {
                val rgb = part["srgbClr"]?.attr() ?: part["sysClr"]?.attr("lastClr")
                hex(rgb)?.let { theme[part.name] = it }
            }
            for ((a,b) in listOf("text1" to "dk1", "text2" to "dk2", "background1" to "lt1",
                "background2" to "lt2", "hyperlink" to "hlink")) theme[b]?.let { theme[a] = it }
        }
        xml.scan("styles.xml", "docDefaults", "style") { node ->
            if (node.name == "docDefaults") {
                for (key in listOf("rPr", "pPr")) {
                    node.find(key)?.children?.forEach { defaults[it.name] = it }
                }
            } else styles[node.attr("styleId") ?: return@scan] = node
            require(styles.size <= 5000)
        }
        xml.scan("numbering.xml", "num", "abstractNum") { n ->
            val key = n.name + (n.attr(n.name + "Id") ?: return@scan)
            lists[key] = n
        }
        // Section properties usually follow the last paragraph. Read them before pagination.
        var section: Node? = null
        xml.scan("document.xml", "background", "sectPr") {
            if (it.name == "background") background = color(it, "color") ?: Color.WHITE
            else if (section == null) section = it
        }
        section?.let { configure(it) }
        xml.scan("document.xml", "p", "tbl") { n ->
            if (n.name == "tbl") table(n) else {
                val p = n["pPr"]
                if (p?.get("pageBreakBefore")?.on() == true) finish()
                val block = paragraph(n, width)
                val text = block.lines.text
                if ('\u000c' in text) {
                    var start = 0
                    for (i in 0..text.length) {
                        if (i == text.length || text[i] == '\u000c') {
                            if (i > start) draw(layout(text.subSequence(start, i), block.props, width))
                            if (i < text.length) finish()
                            start = i + 1
                        }
                    }
                } else draw(block)
                if (p?.get("sectPr")?.get("type")?.attr() == "nextPage") finish()
            }
        }
    }

    private fun configure(s: Node) {
        val size = s["pgSz"]
        pageWidth = ((size?.number("w") ?: 11900) / 20f).roundToInt().coerceIn(100, 2600)
        pageHeight = ((size?.number("h") ?: 16840) / 20f).roundToInt().coerceIn(100, 2600)
        val m = s["pgMar"]
        fun margin(key: String, limit: Int, fallback: Int = 1440) =
            ((m?.number(key) ?: fallback) / 20).coerceIn(0, limit)
        left = margin("left", pageWidth * 17 / 40)
        right = margin("right", pageWidth * 17 / 40)
        top = margin("top", pageHeight * 17 / 40)
        bottom = margin("bottom", pageHeight * 17 / 40)
        headerGap = margin("header", top, 720)
        footerGap = margin("footer", bottom, 720)
        fun ref(tag: String) = relations[s.children.firstOrNull {
            it.name == tag && it.attr("type") == "default"
        }?.attr("id")]
        header = ref("headerReference")
        footer = ref("footerReference")
        y = top
    }

    private fun inherit(id: String?, target: MutableMap<String, Node>, depth: Int = 0) {
        if (depth > 12) return
        val style = styles[id] ?: return
        inherit(style["basedOn"]?.attr(), target, depth + 1)
        for (key in listOf("pPr", "rPr")) {
            style[key]?.children?.forEach { target[it.name] = it }
        }
    }

    private fun image(n: Node, maxWidth: Int): ImageSpan? {
        val id = n.find("blip")?.attr("embed") ?: n.find("imagedata")?.attr("id")
        val name = relations[id] ?: return null
        val entry = zip.getEntry("word/$name") ?: return null
        require(entry.size in 0..16_777_216L)
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true; inSampleSize = 1 }
        zip.getInputStream(entry).use { BitmapFactory.decodeStream(it, null, options) }
        if (options.outWidth <= 0 || options.outHeight <= 0) return null
        val extent = n.find("extent")
        val w = extent?.number("cx")?.div(12700f) ?: options.outWidth * .75f
        val h = extent?.number("cy")?.div(12700f) ?: options.outHeight * .75f
        if (w <= 0 || h <= 0) return null
        val scale = minOf(1f, maxWidth / w, (end - top - 15).coerceAtLeast(1) / h)
        val limit = (max(w, h) * scale * 2).toInt().coerceIn(96, 1280)
        while (max(options.outWidth, options.outHeight) / options.inSampleSize > limit) {
            options.inSampleSize *= 2
        }
        options.inJustDecodeBounds = false
        pixels += (options.outWidth / options.inSampleSize).toLong() * (options.outHeight / options.inSampleSize)
        require(pixels <= 12_000_000)
        val bitmap = zip.getInputStream(entry).use { BitmapFactory.decodeStream(it, null, options) } ?: return null
        val drawable = android.graphics.drawable.BitmapDrawable(android.content.res.Resources.getSystem(), bitmap)
        drawable.setBounds(0, 0, max(1, (w * scale).toInt()), max(1, (h * scale).toInt()))
        return ImageSpan(drawable)
    }

    private fun paragraph(n: Node, available: Int, margin: Boolean = false): Block {
        val p = n["pPr"]
        val props = defaults.toMutableMap()
        inherit(p?.get("pStyle")?.attr() ?: "Normal", props)
        p?.children?.forEach { props[it.name] = it }
        val text = SpannableStringBuilder()
        fun span(obj: Any, start: Int) {
            if (text.length > start) text.setSpan(obj, start, text.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        props["numPr"]?.let { num ->
            val id = num["numId"]?.attr() ?: return@let
            if (id == "0") return@let
            val level = num["ilvl"]?.number() ?: 0
            val abstract = lists["num$id"]?.get("abstractNumId")?.attr()
            val def = lists["abstractNum$abstract"]?.children?.firstOrNull { it.number("ilvl") == level }
            val key = "$id/$level"
            val count = counts[key] ?: def?.get("start")?.number() ?: 1
            counts[key] = count + 1
            if (def?.get("numFmt")?.attr() == "bullet") text.append("•  ")
            else text.append("$count.  ")
            def?.get("pPr")?.get("ind")?.let { props.putIfAbsent("ind", it) }
        }
        var field = false
        fun visit(node: Node) {
            if (node.name in setOf("del", "moveFrom", "pPr", "rPr", "Fallback")) return
            if (node.name != "r") {
                for (child in node.children) visit(child)
                return
            }
            val r = node["rPr"]
            val style = props.toMutableMap()
            inherit(r?.get("rStyle")?.attr(), style)
            r?.children?.forEach { style[it.name] = it }
            if (style["vanish"]?.on() == true) return
            val start = text.length
            for (item in node.children) when (item.name) {
                "t" -> if (!field) text.append(item.text)
                "tab" -> text.append('\t')
                "instrText" -> Unit
                "fldChar" -> field = item.attr("fldCharType") == "begin"
                "br", "cr" -> text.append(if (item.attr("type") == "page") '\u000c' else '\n')
                "noBreakHyphen" -> text.append('\u2011')
                "drawing", "pict" -> image(item, available)?.let {
                    text.append('\ufffc')
                    span(it, text.length - 1)
                }
            }
            if (start == text.length) return
            val arabic = (start until text.length).any { text[it] in '\u0600'..'\u08ff' }
            fun prop(key: String) = (if (arabic) r?.get(key + "Cs") ?: r?.get(key)
                ?: style[key + "Cs"] else null) ?: style[key]
            val size = (prop("sz")?.number() ?: 22).coerceIn(8, 320)
            span(PointSize(size / 2f), start)
            val bold = prop("b")?.on() == true
            val italic = prop("i")?.on() == true
            val font = style["rFonts"]
            val family = (font?.attr(if (arabic) "cs" else "ascii") ?: font?.attr("hAnsi")).orEmpty()
            val face = when {
                family.contains("Courier", true) || family.contains("Consolas", true) -> Typeface.MONOSPACE
                family.contains("Times", true) || family.contains("Cambria", true) ||
                    family.contains("Georgia", true) -> Typeface.SERIF
                else -> null
            }
            if (face == null && !arabic && staticSans != null) {
                span(StaticFace(staticSans!!, bold, italic), start)
            } else {
                if (face != null) span(TypefaceSpan(if (face == Typeface.MONOSPACE) "monospace" else "serif"), start)
                if (bold || italic) span(StyleSpan((if (bold) 1 else 0) or (if (italic) 2 else 0)), start)
            }
            color(style["color"])?.let { span(ForegroundColorSpan(it), start) }
            (color(style["highlight"]) ?: color(r?.get("shd"), "fill"))?.let {
                span(BackgroundColorSpan(it), start)
            }
            if (style["u"]?.let { it.on() && it.attr() != "none" } == true) span(UnderlineSpan(), start)
            if (style["strike"]?.on() == true) span(StrikethroughSpan(), start)
            when (style["vertAlign"]?.attr()) {
                "superscript" -> { span(SuperscriptSpan(), start); span(RelativeSizeSpan(.7f), start) }
                "subscript" -> { span(SubscriptSpan(), start); span(RelativeSizeSpan(.7f), start) }
            }
            require(text.length <= 100000)
        }
        visit(n)
        if (margin && n.find("instrText") != null && text.toString().trim().toIntOrNull() != null) {
            text.replace(0, text.length, number.toString())
        }
        return layout(text, props, available)
    }

    // Skia can encode variable Roboto as Type 3 glyphs. PDFium then inserts
    // line breaks between letters. Use Android's static variant where available.
    private val staticSans by lazy {
        val font = File("/system/fonts/RobotoStatic-Regular.ttf")
        if (font.isFile) runCatching { Typeface.createFromFile(font) }.getOrNull() else null
    }

    private class StaticFace(val font: Typeface, val bold: Boolean, val italic: Boolean) :
        MetricAffectingSpan() {
        override fun updateMeasureState(paint: TextPaint) {
            paint.typeface = font
            paint.isFakeBoldText = bold
            paint.textSkewX = if (italic) -.25f else 0f
        }
        override fun updateDrawState(paint: TextPaint) = updateMeasureState(paint)
    }

    private class PointSize(val points: Float) : MetricAffectingSpan() {
        override fun updateMeasureState(paint: TextPaint) { paint.textSize = points }
        override fun updateDrawState(paint: TextPaint) { paint.textSize = points }
    }

    private data class Block(val lines: StaticLayout, val x: Int, val before: Int, val after: Int,
                             val props: Map<String, Node>)

    private fun layout(text: CharSequence, props: Map<String, Node>, available: Int): Block {
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG).apply {
            color = Color.BLACK
            textSize = ((props["sz"]?.number() ?: 22).coerceIn(8, 320) / 2f)
        }
        val dir = if (props["bidi"]?.on() == true) TextDirectionHeuristics.RTL
                  else TextDirectionHeuristics.FIRSTSTRONG_LTR
        val rtl = dir.isRtl(text, 0, text.length)
        val align = props["jc"]?.attr()
        val alignment = when (align) {
            "center" -> Layout.Alignment.ALIGN_CENTER
            "right" -> if (rtl) Layout.Alignment.ALIGN_NORMAL else Layout.Alignment.ALIGN_OPPOSITE
            "left" -> if (rtl) Layout.Alignment.ALIGN_OPPOSITE else Layout.Alignment.ALIGN_NORMAL
            "end" -> Layout.Alignment.ALIGN_OPPOSITE
            else -> Layout.Alignment.ALIGN_NORMAL
        }
        val ind = props["ind"]
        fun indent(a: String, b: String) =
            ((ind?.number(a) ?: ind?.number(b) ?: 0) / 20).coerceIn(0, available / 3)
        val x = indent("left", if (rtl) "end" else "start")
        val w = max(1, available - x - indent("right", if (rtl) "start" else "end"))
        val space = props["spacing"]
        val line = space?.number("line") ?: 240
        val mult = if (space?.attr("lineRule") in setOf("exact", "atLeast"))
            line / (20 * paint.fontSpacing) else line / 240f
        val builder = StaticLayout.Builder.obtain(text, 0, text.length, paint, w)
            .setTextDirection(dir).setAlignment(alignment)
            .setLineSpacing(0f, mult.coerceIn(.7f, 4f)).setIncludePad(false)
        val first = indent("firstLine", "firstLine")
        if (first > 0) builder.setIndents(if (rtl) null else intArrayOf(first, 0),
            if (rtl) intArrayOf(first, 0) else null)
        if (align == "both" && android.os.Build.VERSION.SDK_INT >= 26) {
            builder.setJustificationMode(Layout.JUSTIFICATION_MODE_INTER_WORD)
        }
        fun gap(key: String) = ((space?.number(key) ?: 0) / 20).coerceIn(0, pageHeight)
        return Block(builder.build(), x, gap("before"), gap("after"), props)
    }

    private fun draw(block: Block) {
        val lines = block.lines
        if (lines.text.isNotBlank()) content = true
        y += block.before
        var line = 0
        while (line < lines.lineCount) {
            val from = lines.getLineTop(line)
            if (y + lines.getLineBottom(line) - from > end) finish()
            var last = line
            while (last + 1 < lines.lineCount && y + lines.getLineBottom(last + 1) - from <= end) last++
            val height = lines.getLineBottom(last) - from
            val canvas = page()
            canvas.save()
            canvas.translate((left + block.x).toFloat(), y.toFloat())
            color(block.props["shd"], "fill")?.let {
                brush.style = Paint.Style.FILL
                brush.color = it
                canvas.drawRect(0f, 0f, lines.width.toFloat(), height.toFloat(), brush)
            }
            canvas.clipRect(0, 0, lines.width, height)
            canvas.translate(0f, -from.toFloat())
            lines.draw(canvas)
            canvas.restore()
            y += height
            line = last + 1
        }
        y += block.after
    }

    private fun table(table: Node) {
        val settings = table["tblPr"]
        val style = styles[settings?.get("tblStyle")?.attr()]
        val border = settings?.get("tblBorders") ?: style?.get("tblPr")?.get("tblBorders")
        val rows = table.children.filter { it.name == "tr" }
        if (rows.isEmpty()) return
        val grid = table["tblGrid"]?.children?.map { (it.number("w") ?: 1).coerceIn(1, 100000) }
        val columns = grid?.size?.takeIf { it > 0 } ?: rows.maxOf { it.children.count { c -> c.name == "tc" } }
        require(columns in 1..256)
        val weights = grid?.takeIf { it.isNotEmpty() } ?: List(columns) { 1 }
        val total = weights.sum()
        val size = settings?.get("tblW")
        val value = size?.number("w")?.coerceIn(0, 100000) ?: 0
        val w = when (size?.attr("type")) {
            "pct" -> (width * (value / 5000f)).roundToInt()
            "dxa" -> value / 20
            else -> total / 20
        }.takeIf { it in 15..width } ?: width
        val start = left + when (settings?.get("jc")?.attr()) {
            "center" -> (width - w) / 2
            "right" -> width - w
            else -> 0
        }
        val reverse = settings?.get("bidiVisual")?.on() == true
        data class Cell(val x: Int, val width: Int, val props: Node?, val blocks: List<Block>)
        for ((index, row) in rows.withIndex()) {
            val cells = arrayListOf<Cell>()
            var col = 0
            var weight = 0
            var height = ((row["trPr"]?.get("trHeight")?.number() ?: 0) / 20).coerceIn(0, end - top)
            for (tc in row.children.filter { it.name == "tc" }) {
                if (col >= columns) break
                val props = tc["tcPr"]
                val span = (props?.get("gridSpan")?.number() ?: 1).coerceIn(1, columns - col)
                val x = (w * (weight.toDouble() / total)).roundToInt()
                repeat(span) { weight += weights[col++] }
                val cw = max(1, (w * (weight.toDouble() / total)).roundToInt() - x)
                val blocks = tc.children.filter { it.name == "p" }.map { paragraph(it, max(1, cw - 10)) }
                height = max(height, 4 + blocks.sumOf { it.lines.height + it.before + it.after })
                cells.add(Cell(start + if (reverse) w - x - cw else x, cw, props, blocks))
            }
            if (y + height > end && y > top) finish()
            val band = if (index == 0) "firstRow" else if (index % 2 == 1) "band1Horz" else "band2Horz"
            val bandProps = style?.children?.firstOrNull { it.attr("type") == band }?.get("tcPr")
            var offset = 0
            while (offset < height) {
                val slice = min(height - offset, end - y)
                if (slice <= 0) { finish(); continue }
                val canvas = page()
                for (cell in cells) {
                    canvas.save()
                    canvas.translate(cell.x.toFloat(), y.toFloat())
                    canvas.clipRect(0, 0, cell.width, slice)
                    val fill = color(cell.props?.get("shd") ?: bandProps?.get("shd")
                        ?: style?.get("tcPr")?.get("shd"), "fill")
                    if (fill != null) canvas.drawColor(fill)
                    val edges = cell.props?.get("tcBorders")
                    for (side in listOf("top", "bottom", "left", "right")) {
                        val edge = edges?.get(side) ?: border?.get(side) ?: continue
                        if (edge.attr() in setOf("nil", "none")) continue
                        brush.color = color(edge, "color") ?: Color.BLACK
                        brush.strokeWidth = ((edge.number("sz") ?: 4) / 8f).coerceIn(.25f, 10f)
                        val right = cell.width.toFloat()
                        val down = slice.toFloat()
                        when (side) {
                            "left" -> canvas.drawLine(0f, 0f, 0f, down, brush)
                            "right" -> canvas.drawLine(right, 0f, right, down, brush)
                            "top" -> canvas.drawLine(0f, 0f, right, 0f, brush)
                            "bottom" -> canvas.drawLine(0f, down, right, down, brush)
                        }
                    }
                    var cy = 2 - offset
                    for (b in cell.blocks) {
                        cy += b.before
                        canvas.save()
                        canvas.translate((5 + b.x).toFloat(), cy.toFloat())
                        b.lines.draw(canvas)
                        canvas.restore()
                        cy += b.lines.height + b.after
                    }
                    canvas.restore()
                }
                y += slice
                offset += slice
                content = true
            }
        }
    }
}
