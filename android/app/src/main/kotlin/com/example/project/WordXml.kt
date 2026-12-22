package com.example.project

import android.util.Xml
import org.xmlpull.v1.XmlPullParser
import java.util.zip.ZipFile

/** Read just the requested subtrees, so the whole document never needs a DOM. */
internal class WordXml(private val zip: ZipFile, private val folder: String = "word") {
    class Node(val name: String, val attrs: Map<String, String>) {
        val children = ArrayList<Node>()
        var text = ""
        operator fun get(key: String) = children.firstOrNull { it.name == key }
        fun attr(key: String = "val") = attrs[key]
        fun number(key: String = "val") = attr(key)?.toIntOrNull()
        fun on() = attr() !in setOf("false", "off", "0")
        fun find(key: String): Node? {
            if (name == key) return this
            for (child in children) child.find(key)?.let { return it }
            return null
        }
    }

    fun scan(file: String, vararg tags: String, consume: (Node) -> Unit) {
        val entry = zip.getEntry("$folder/$file") ?: return
        val limit = if (file == "document.xml") 24_000_000L else 4_000_000L
        require(entry.size in 1..limit)
        zip.getInputStream(entry).use { stream ->
            val xml = Xml.newPullParser()
            xml.setFeature(XmlPullParser.FEATURE_PROCESS_DOCDECL, false)
            xml.setInput(stream, null)
            val stack = ArrayList<Node>()
            var count = 0
            while (true) {
                val event = xml.nextToken()
                require(event != XmlPullParser.DOCDECL && xml.depth <= 96)
                when (event) {
                    XmlPullParser.END_DOCUMENT -> return
                    XmlPullParser.START_TAG -> if (stack.isNotEmpty() || xml.name in tags) {
                        require(++count <= 60000 && xml.attributeCount <= 128)
                        val attrs = (0 until xml.attributeCount).associate {
                            (if (folder == "ppt" && xml.getAttributeName(it) == "id" && xml.getAttributeNamespace(it).orEmpty().endsWith("/relationships")) "r:id" else xml.getAttributeName(it)) to xml.getAttributeValue(it)
                        }
                        val node = Node(xml.name, attrs)
                        stack.lastOrNull()?.children?.add(node)
                        stack.add(node)
                    }
                    XmlPullParser.TEXT, XmlPullParser.CDSECT, XmlPullParser.ENTITY_REF ->
                        if (stack.lastOrNull()?.name == "t") {
                            val node = stack.last()
                            node.text += xml.text.orEmpty()
                            require(node.text.length <= 100000)
                        }
                    XmlPullParser.END_TAG -> if (stack.isNotEmpty()) {
                        val node = stack.removeAt(stack.lastIndex)
                        if (stack.isEmpty()) {
                            consume(node)
                            count = 0
                        }
                    }
                }
            }
        }
    }
}
