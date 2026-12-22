package com.example.project

import android.graphics.*
import android.graphics.pdf.PdfDocument
import android.text.*
import android.text.style.*
import com.example.project.WordXml.Node
import java.io.File
import java.net.URI
import java.util.zip.ZipFile
import kotlin.math.*

/** Static OOXML slides. Only package-local relationships are followed. */
internal class SlideReader private constructor(private val zip: ZipFile) {
    companion object {
        fun convert(source: File) = ZipFile(source).use { zip ->
            val pdf = PdfDocument()
            try {
                SlideReader(zip).draw(pdf)
                File(source.path + ".partial.pdf").outputStream().buffered().use { pdf.writeTo(it) }
            } finally {
                pdf.close()
            }
        }
    }

    private val xml = WordXml(zip, "ppt")
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val colors = mutableMapOf<String, Int>()
    private var budget = 96_000_000L
    private val images = mutableMapOf<String, Bitmap>()
    private var pixels = 0L
    private var visible = false
    private fun Node.pt(key: String) = (number(key) ?: 0) / 12700f

    private fun read(file: String, tag: String): Node? {
        budget -= zip.getEntry("ppt/$file")?.size ?: return null
        require(budget >= 0)
        var root: Node? = null
        xml.scan(file, tag) { root = it }
        return root
    }

    private inner class Part(val file: String, tag: String) {
        val root = read(file, tag)
        val tree = root?.get("cSld")?.get("spTree")
        val links = mutableMapOf<String, String>()
        private val types = mutableMapOf<String, String>()
        init {
            val folder = file.substringBeforeLast('/', "")
            val rels = (if (folder.isEmpty()) "" else "$folder/") +
                "_rels/" + file.substringAfterLast('/') + ".rels"
            read(rels, "Relationships")?.children?.forEach { rel ->
                if (rel.attr("TargetMode") == "External") return@forEach
                val target = rel.attr("Target") ?: return@forEach
                val path = runCatching { URI("/ppt/$file").resolve(target).normalize().path }
                    .getOrNull() ?: return@forEach
                if (!path.startsWith("/ppt/") || ".." in path.split('/')) return@forEach
                val id = rel.attr("Id") ?: return@forEach
                links[id] = path.removePrefix("/ppt/")
                types[rel.attr("Type")?.substringAfterLast('/') ?: ""] = links.getValue(id)
            }
        }
        fun related(type: String, tag: String) = types[type]?.let { Part(it, tag) }
        fun placeholder(ph: Node?): Node? {
            if (ph == null) return null
            val type = ph.attr("type")
            return tree?.children?.firstOrNull {
                val candidate = it.find("ph") ?: return@firstOrNull false
                if (file.startsWith("slideMasters/")) {
                    candidate.attr("type") == when (type) {
                        "ctrTitle" -> "title"
                        null, "subTitle", "obj" -> "body"
                        else -> type
                    }
                } else (candidate.number("idx") ?: 0) == (ph.number("idx") ?: 0)
            }
        }
    }

    private fun draw(pdf: PdfDocument) {
        val deck = Part("presentation.xml", "presentation")
        val size = deck.root?.get("sldSz")
        val w = size?.pt("cx")?.roundToInt() ?: 720
        val h = size?.pt("cy")?.roundToInt() ?: 540
        require(w in 1..4096 && h in 1..4096)
        val slides = requireNotNull(deck.root?.get("sldIdLst")).children.filter { it.name == "sldId" }
        require(slides.size in 1..600)
        var layout: Part? = null
        var master: Part? = null
        slides.forEachIndexed { index, id ->
            val slide = Part(deck.links.getValue(requireNotNull(id.attr("r:id"))), "sld")
            require(slide.tree != null)
            val next = slide.related("slideLayout", "sldLayout")
            if (index == 0 || next?.file != layout?.file) {
                layout = next
                master = layout?.related("slideMaster", "sldMaster")
                colors.clear()
                val theme = master?.related("theme", "theme") ?: deck.related("theme", "theme")
                theme?.root?.find("clrScheme")?.children?.forEach { entry ->
                    color(entry)?.let { colors[entry.name] = it }
                }
                master?.root?.get("clrMap")?.attrs?.forEach { (key, value) ->
                    colors[value]?.let { colors[key] = it }
                }
            }
            val page = pdf.startPage(PdfDocument.PageInfo.Builder(w, h, index + 1).create())
            try {
                val c = page.canvas
                c.drawColor(Color.WHITE)
                val bounds = RectF(0f, 0f, w.toFloat(), h.toFloat())
                for (part in listOfNotNull(slide, layout, master)) {
                    val bg = part.root?.get("cSld")?.get("bg") ?: continue
                    val props = bg["bgPr"] ?: bg["bgRef"]
                    color(props?.get("solidFill") ?: props)?.let { c.drawColor(it) }
                    picture(c, part, props?.get("blipFill"), bounds)
                    break
                }
                if (slide.root?.attr("showMasterSp") != "0" && layout?.root?.attr("showMasterSp") != "0")
                    master?.let { shapes(c, it, it.tree, null, null, true) }
                layout?.let { shapes(c, it, it.tree, null, null, true) }
                shapes(c, slide, slide.tree, layout, master, false)
            } finally {
                pdf.finishPage(page)
            }
        }
        require(visible) { "No supported slide content" }
    }

    private fun color(fill: Node?): Int? {
        val rgb = fill?.get("srgbClr")?.attr() ?: fill?.get("sysClr")?.attr("lastClr")
        if (rgb?.length == 6) return rgb.toIntOrNull(16)?.or(0xff000000.toInt())
        val key = fill?.get("schemeClr")?.attr() ?: return null
        return colors[key] ?: when (key) {
            "bg1", "lt1" -> Color.WHITE
            "tx1", "dk1" -> Color.BLACK
            else -> null
        }
    }

    private fun picture(c: Canvas, part: Part, fill: Node?, box: RectF) {
        val id = fill?.get("blip")?.attr("embed") ?: return
        val path = part.links[id] ?: return
        val bitmap = images[path] ?: decode(path, box)?.also { images[path] = it } ?: return
        drawPicture(c, bitmap, fill, box)
    }

    private fun decode(path: String, box: RectF): Bitmap? {
        val entry = zip.getEntry("ppt/$path") ?: return null
        if (entry.size !in 1..24_000_000L) return null
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        zip.getInputStream(entry).use { BitmapFactory.decodeStream(it, null, opts) }
        if (opts.outWidth !in 1..50000 || opts.outHeight !in 1..50000) return null
        opts.inJustDecodeBounds = false
        opts.inSampleSize = 1
        val limit = (max(box.width(), box.height()) * 3).toInt().coerceIn(600, 1800)
        while (max(opts.outWidth, opts.outHeight) / opts.inSampleSize > limit) opts.inSampleSize *= 2
        pixels += opts.outWidth.toLong() * opts.outHeight / opts.inSampleSize / opts.inSampleSize
        require(pixels <= 48_000_000)
        return zip.getInputStream(entry).use { BitmapFactory.decodeStream(it, null, opts) }
    }

    private fun drawPicture(c: Canvas, bitmap: Bitmap, fill: Node, box: RectF) {
        val crop = fill["srcRect"]
        fun cut(side: String, n: Int) = (n * (crop?.number(side) ?: 0).coerceIn(0, 100000) / 100000)
        val src = Rect(cut("l", bitmap.width), cut("t", bitmap.height),
            bitmap.width - cut("r", bitmap.width), bitmap.height - cut("b", bitmap.height))
        paint.color = Color.WHITE
        c.drawBitmap(bitmap, src, box, paint)
        visible = true
    }

    private fun shapes(c: Canvas, part: Part, tree: Node?, layout: Part?, master: Part?, backdrop: Boolean) {
        for (shape in tree?.children.orEmpty()) {
            if (shape.name !in listOf("pic", "sp", "cxnSp", "grpSp", "graphicFrame")) continue
            val ph = shape.children.firstOrNull { it.name.startsWith("nv") }?.find("ph")
            if (backdrop && ph != null) continue
            val template = layout?.placeholder(ph)
            val base = master?.placeholder(template?.find("ph") ?: ph)
            val props = shape["spPr"]
            val x = props?.get("xfrm") ?: shape["xfrm"] ?: shape["grpSpPr"]?.get("xfrm")
                ?: template?.get("spPr")?.get("xfrm") ?: base?.get("spPr")?.get("xfrm") ?: continue
            val off = x["off"] ?: continue
            val ext = x["ext"] ?: continue
            val w = ext.pt("cx")
            val h = ext.pt("cy")
            val box = RectF(0f, 0f, w, h)
            c.save()
            try {
                c.translate(off.pt("x"), off.pt("y"))
                c.rotate((x.number("rot") ?: 0) / 60000f, w/2, h/2)
                if (shape.name == "grpSp") {
                    val dim = x["chExt"] ?: continue
                    val origin = x["chOff"] ?: continue
                    if (dim.pt("cx") <= 0 || dim.pt("cy") <= 0) continue
                    c.scale(w / dim.pt("cx"), h / dim.pt("cy"))
                    c.translate(-origin.pt("x"), -origin.pt("y"))
                    shapes(c, part, shape, layout, master, backdrop)
                    continue
                }
                val kind = props?.get("prstGeom")?.attr("prst")
                val style = shape["style"]
                fun drawShape(value: Int, line: Boolean) {
                    paint.color = value
                    paint.style = if (line) Paint.Style.STROKE else Paint.Style.FILL
                    paint.strokeWidth = props?.get("ln")?.pt("w")?.coerceAtLeast(0.7f) ?: 1f
                    when (kind) {
                        "ellipse" -> c.drawOval(box, paint)
                        "roundRect" -> c.drawRoundRect(box, 8f, 8f, paint)
                        "line", "straightConnector1" -> c.drawLine(0f, 0f, w, h, paint)
                        else -> c.drawRect(box, paint)
                    }
                    if (!backdrop) visible = true
                }
                if (props?.get("noFill") == null) {
                    color(props?.get("solidFill") ?: style?.get("fillRef"))?.let { drawShape(it, false) }
                }
                picture(c, part, shape["blipFill"] ?: props?.get("blipFill"), box)
                color(props?.get("ln")?.get("solidFill"))?.let { drawShape(it, true) }
                val title = ph?.attr("type") in listOf("title", "ctrTitle")
                val defaults = master?.root?.get("txStyles")?.get(if (title) "titleStyle" else "bodyStyle")
                shape["txBody"]?.let { body ->
                    text(c, body, box, if (title) 32 else 18,
                        color(style?.get("fontRef")) ?: colors["tx1"] ?: Color.BLACK,
                        template?.get("txBody"), if (ph != null) defaults else null)
                }
                shape.find("tbl")?.let { table(c, it, w, h) }
            } finally {
                c.restore()
            }
        }
    }

    private fun table(c: Canvas, table: Node, w: Float, h: Float) {
        val cols = table["tblGrid"]?.children?.map { it.pt("w") } ?: return
        val rows = table.children.filter { it.name == "tr" }
        val total = rows.sumOf { it.pt("h").toDouble() }.toFloat()
        val width = cols.sum()
        if (total <= 0 || width <= 0) return
        var y = 0f
        for (row in rows) {
            val bottom = y + h * row.pt("h") / total
            var x = 0f
            row.children.filter { it.name == "tc" }.take(cols.size).forEachIndexed { i, cell ->
                val rect = RectF(x, y, x + w * cols[i] / width, bottom)
                paint.style = Paint.Style.FILL
                paint.color = color(cell["tcPr"]?.get("solidFill")) ?: Color.WHITE
                c.drawRect(rect, paint)
                paint.style = Paint.Style.STROKE
                paint.color = Color.GRAY
                paint.strokeWidth = 0.6f
                c.drawRect(rect, paint)
                cell["txBody"]?.let { text(c, it, rect, 14, Color.BLACK) }
                x = rect.right
            }
            y = bottom
        }
    }

    private fun text(c: Canvas, body: Node, box: RectF, size: Int, ink: Int,
                     template: Node? = null, defaults: Node? = null) {
        val bp = body["bodyPr"]
        fun inset(key: String, fallback: Float) = if (bp?.number(key) == null) fallback else bp.pt(key)
        val left = inset("lIns", 6f)
        val top = inset("tIns", 3f)
        val width = (box.width() - left - inset("rIns", 6f)).toInt()
        val height = box.height() - top - inset("bIns", 3f)
        if (width !in 1..5000 || height <= 0) return
        val lines = mutableListOf<Pair<Float, StaticLayout>>()
        var used = 0f
        for (p in body.children.filter { it.name == "p" }) {
            val props = p["pPr"]
            val level = "lvl" + ((props?.number("lvl") ?: 0) + 1) + "pPr"
            val styles = listOfNotNull(props, body["lstStyle"]?.get(level),
                template?.get("lstStyle")?.get(level), defaults?.get(level))
            val s = SpannableStringBuilder()
            val bullet = styles.firstNotNullOfOrNull { it["buNone"] ?: it["buChar"] }
            bullet?.attr("char")?.let { s.append(it).append(" ") }
            for (run in p.children) {
                if (run.name == "br") s.append('\n')
                val value = run["t"]?.text ?: continue
                val start = s.length
                s.append(value)
                val fonts = listOfNotNull(run["rPr"]) + styles.mapNotNull { it["defRPr"] }
                fun property(key: String) = fonts.firstNotNullOfOrNull { it.attr(key) }
                fun span(item: Any) {
                    if (s.length > start) s.setSpan(item, start, s.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                }
                val points = property("sz")?.toIntOrNull()?.div(100) ?: size
                span(AbsoluteSizeSpan(points.coerceIn(4, 200)))
                val bold = property("b") in listOf("1", "true")
                val italic = property("i") in listOf("1", "true")
                if (bold || italic) span(StyleSpan((if (bold) 1 else 0) + (if (italic) 2 else 0)))
                fonts.firstNotNullOfOrNull { color(it["solidFill"]) }?.let { span(ForegroundColorSpan(it)) }
            }
            if (s.isBlank()) { used += size * 0.45f; continue }
            visible = true
            val rtl = props?.attr("rtl") == "1" || TextDirectionHeuristics.FIRSTSTRONG_LTR.isRtl(s, 0, s.length)
            val align = when (styles.firstNotNullOfOrNull { it.attr("algn") }) {
                "ctr" -> Layout.Alignment.ALIGN_CENTER
                "r" -> if (rtl) Layout.Alignment.ALIGN_NORMAL else Layout.Alignment.ALIGN_OPPOSITE
                "l" -> if (rtl) Layout.Alignment.ALIGN_OPPOSITE else Layout.Alignment.ALIGN_NORMAL
                else -> Layout.Alignment.ALIGN_NORMAL
            }
            val font = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { textSize = size.toFloat(); color = ink }
            val line = StaticLayout.Builder.obtain(s, 0, s.length, font, width)
                .setIncludePad(false).setAlignment(align)
                .setTextDirection(if (rtl) TextDirectionHeuristics.RTL else TextDirectionHeuristics.LTR).build()
            lines.add(used to line)
            used += line.height
        }
        if (lines.isEmpty()) return
        val scale = min(1f, height / used)
        val gap = height - used * scale
        val dy = when (bp?.attr("anchor") ?: template?.get("bodyPr")?.attr("anchor")) {
            "ctr" -> gap / 2
            "b" -> gap
            else -> 0f
        }
        c.save()
        c.translate(box.left + left + width * (1 - scale) / 2, box.top + top + dy)
        c.scale(scale, scale)
        for ((offset, line) in lines) {
            c.save()
            c.translate(0f, offset)
            line.draw(c)
            c.restore()
        }
        c.restore()
    }
}

