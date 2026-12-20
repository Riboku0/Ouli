package com.example.project

import com.example.project.WordXml.Node
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Word 97–2003: read the main story through the CFB streams and FIB/CLX piece table.
 * Never evaluate fields, embedded objects or macros. */
internal class LegacyWord(file: File) {
    private val data = file.readBytes()
    private val bytes = buffer(data)
    private val sector: Int
    private val fat: IntArray
    private val directory: ByteBuffer
    private val miniFat by lazy { buffer(chain(bytes.getInt(60), bytes.getInt(64) * sector)) }
    private val mini by lazy { chain(directory.getInt(116), directory.getInt(120)) }

    init {
        require(bytes.getLong(0) == 0xe11ab1a1e011cfd0UL.toLong())
        sector = 1 shl bytes.getShort(30).toInt()
        require(sector == 512 || sector == 4096)
        val blocks = data.size / sector - 1
        val count = bytes.getInt(44)
        require(count in 1..(blocks * 4 / sector + 2))
        fat = IntArray(count)
        var index = 0
        var difat = 76
        var entries = 109
        while (index < count) {
            for (i in 0 until minOf(count - index, entries)) {
                fat[index++] = offset(bytes.getInt(difat + i * 4))
            }
            if (index < count) {
                difat = offset(bytes.getInt(if (difat == 76) 68 else difat + entries * 4))
                entries = sector / 4 - 1
            }
        }
        directory = buffer(chain(bytes.getInt(48), null))
    }

    private fun buffer(array: ByteArray) = ByteBuffer.wrap(array).order(ByteOrder.LITTLE_ENDIAN)

    private fun offset(id: Int): Int {
        require(id in 0 until (data.size / sector - 1))
        return (id + 1) * sector
    }

    private fun chain(first: Int, length: Int?, small: Boolean = false): ByteArray {
        val unit = if (small) 64 else sector
        val limit = length ?: minOf(data.size, 1024 * 1024)
        require(limit in 0..data.size)
        val out = ByteArray(limit)
        var position = 0
        var id = first
        val seen = java.util.BitSet()
        while (id != -2 && position < limit) {
            require(id in 0 until data.size / unit && !seen[id])
            seen.set(id)
            val n = minOf(unit, limit - position)
            val start = if (small) id * unit else offset(id)
            (if (small) mini else data).copyInto(out, position, start, start + n)
            position += n
            id = if (small) miniFat.getInt(id * 4)
                else bytes.getInt(fat[id * 4 / sector] + (id * 4) % sector)
        }
        require(length == null || position == length)
        return if (position == limit) out else out.copyOf(position)
    }

    private fun stream(name: String): ByteBuffer {
        for (i in 0 until directory.limit() step 128) {
            if (directory.get(i + 66).toInt() != 2) continue
            val n = directory.getShort(i + 64).toInt() - 2
            if (n != name.length * 2 ||
                String(directory.array(), i, n, Charsets.UTF_16LE) != name) continue
            val size = directory.getInt(i + 120)
            return buffer(chain(directory.getInt(i + 116), size, size < 4096))
        }
        error("Missing Word stream")
    }

    // MS-DOC PlcBteChpx / ChpxFkp: file offsets point at direct formatting runs.
    private fun formatting(doc: ByteBuffer, table: ByteBuffer): java.util.TreeMap<Int, Node> {
        val runs = java.util.TreeMap<Int, Node>()
        val pos = doc.getInt(250)
        val size = doc.getInt(254)
        if (pos < 0 || size !in 12..(table.limit() - pos) || size % 8 != 4) return runs
        val count = (size - 4) / 8
        val plain = Node("rPr", emptyMap())
        val palette = listOf("auto", "000000", "0000FF", "00FFFF", "00FF00", "FF00FF",
            "FF0000", "FFFF00", "FFFFFF", "000080", "008080", "008000", "800080",
            "800000", "808000", "808080", "C0C0C0")
        fun byte(i: Int) = doc.get(i).toInt() and 255
        for (i in 0 until minOf(count, 4096)) {
            val page = table.getInt(pos + 4 * (count + 1 + i)) and 0x3fffff
            if (page >= doc.limit() / 512) continue
            val base = page * 512
            val n = byte(base + 511)
            if (n !in 1..101) continue
            for (j in 0 until n) {
                if (runs.size >= 32000) return runs
                val start = doc.getInt(base + 4 * j)
                val end = doc.getInt(base + 4 * j + 4)
                if (start < 0 || end <= start || end > doc.limit()) continue
                runs[end] = plain
                runs[start] = plain
                val delta = 2 * byte(base + 4 * (n + 1) + j)
                if (delta == 0) continue
                var p = base + delta
                val limit = p + 1 + byte(p)
                if (limit > base + 511) continue
                p++
                val props = Node("rPr", emptyMap())
                fun add(key: String, v: String) {
                    props.children.add(Node(key, mapOf("val" to v)))
                }
                while (p + 2 < limit) {
                    val op = doc.getShort(p).toInt() and 65535
                    p += 2
                    val length = when (op ushr 13) {
                        0, 1 -> 1
                        2, 4, 5 -> 2
                        3 -> 4
                        6 -> byte(p) + 1
                        else -> 3
                    }
                    if (p + length > limit) break
                    val v = byte(p)
                    when (op) {
                        0x0835, 0x085c -> add("b", (v and 1).toString())
                        0x0836, 0x085d -> add("i", (v and 1).toString())
                        0x0837 -> add("strike", (v and 1).toString())
                        0x2a3e -> add("u", if (v == 0) "none" else "single")
                        0x4a43, 0x4a61 -> add("sz", doc.getShort(p).toString())
                        0x2a42, 0x2a0c -> palette.getOrNull(v)?.let {
                            add(if (op == 0x2a42) "color" else "highlight", it)
                        }
                        0x6870 -> if (byte(p + 3) == 0) {
                            add("color", "%02X%02X%02X".format(v, byte(p + 1), byte(p + 2)))
                        }
                    }
                    p += length
                }
                runs[start] = props
            }
        }
        return runs
    }

    fun paragraphs(emit: (Node, Boolean) -> Unit) {
        val doc = stream("WordDocument")
        require(doc.getShort(0).toInt() and 0xffff == 0xa5ec)
        val flags = doc.getShort(10).toInt()
        require(flags and 0x8100 == 0) { "Encrypted document" }
        val table = stream(if (flags and 512 != 0) "1Table" else "0Table")
        val chars = doc.getInt(76)
        require(chars in 1..1_500_000)
        var pos = doc.getInt(418)
        while (table.get(pos).toInt() == 1) {
            pos += 3 + (table.getShort(pos + 1).toInt() and 0xffff)
        }
        require(table.get(pos).toInt() == 2)
        val len = table.getInt(pos + 1)
        require(len in 16..table.limit() && (len - 4) % 12 == 0)
        val count = (len - 4) / 12
        val cp = pos + 5
        val pcd = cp + 4 * (count + 1)
        val result = StringBuilder()
        val styles = formatting(doc, table)
        val changes = mutableMapOf<Int, Node>()
        val plain = Node("rPr", emptyMap())
        for (i in 0 until count) {
            if (result.length >= chars) break
            require(table.getInt(cp + i * 4) == result.length)
            val end = minOf(chars, table.getInt(cp + i * 4 + 4))
            val n = end - result.length
            require(n > 0)
            val fc = docOffset(table, pcd + i * 8 + 2)
            require(fc.first >= 0 && fc.first <= doc.limit() - n * fc.second)
            changes[result.length] = styles.floorEntry(fc.first)?.value ?: plain
            for ((off, props) in styles.subMap(fc.first, fc.first + n * fc.second)) {
                changes[result.length + (off - fc.first) / fc.second] = props
                require(changes.size <= 100000)
            }
            result.append(String(doc.array(), fc.first, n * fc.second,
                if (fc.second == 1) charset("windows-1252") else Charsets.UTF_16LE))
        }
        require(result.length == chars)
        var instruction = false
        var paragraph = Node("p", emptyMap())
        val text = StringBuilder()
        val empty = Node("rPr", emptyMap())
        var props = empty
        fun flush() {
            if (text.isEmpty()) return
            val run = Node("r", emptyMap())
            run.children.add(props)
            run.children.add(Node("t", emptyMap()).also { it.text = text.toString() })
            paragraph.children.add(run)
            text.clear()
        }
        for ((index, c) in result.withIndex()) {
            changes[index]?.let { flush(); props = it }
            when (c) {
                '\u0013' -> instruction = true
                '\u0014', '\u0015' -> instruction = false
                else -> if (!instruction) when (c) {
                    '\r', '\u000b', '\u000c' -> {
                        flush()
                        emit(paragraph, c == '\u000c')
                        paragraph = Node("p", emptyMap())
                    }
                    '\u0007' -> text.append("   ")
                    '\t' -> text.append(c)
                    else -> if (c >= ' ') text.append(c)
                }
            }
        }
        flush()
        if (paragraph.children.isNotEmpty()) emit(paragraph, false)
    }

    private fun docOffset(table: ByteBuffer, index: Int): Pair<Int, Int> {
        val fc = table.getInt(index)
        return if (fc and 0x40000000 != 0) (fc and 0x3fffffff) / 2 to 1 else fc to 2
    }
}
