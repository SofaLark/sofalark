package com.sofalark.core

import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.io.InputStreamReader

/** Reads JSON piece by piece: a service can answer with fifty thousand films at once, which a phone shouldn't hold as one tree. */
class JsonReader(input: InputStream) {
    private val r = InputStreamReader(input, Charsets.UTF_8)
    private val buf = CharArray(16384)
    private var n = 0
    private var p = 0
    private val sb = StringBuilder()

    private fun peek(): Int {
        if (p == n) { n = r.read(buf); p = 0; if (n <= 0) { n = 0; return -1 } }
        return buf[p].code
    }
    private fun next(): Char { val c = peek(); if (c < 0) throw EOFException(); p++; return c.toChar() }
    private fun skip(): Int { while (true) { val c = peek(); if (c == 32 || c in 9..13 || c == 0xFEFF) p++ else return c } }
    private fun fail(): Nothing = throw IOException("not JSON")

    /** A whole value: Map, List, String, Long, Double, Boolean or null. */
    fun value(depth: Int = 0): Any? {
        if (depth > 60) fail()
        return when (val c = skip()) {
            '{'.code -> { val m = LinkedHashMap<String, Any?>(); members { k -> m[k] = value(depth + 1) }; m }
            '['.code -> { val l = ArrayList<Any?>(); items { l.add(value(depth + 1)) }; l }
            '"'.code -> string()
            't'.code, 'f'.code, 'n'.code -> word()
            else -> if (c == '-'.code || c in 48..57) number() else fail()
        }
    }

    /** Hands out the objects of a list one by one. Some servers send {"0": {...}, "1": {...}} for a list. */
    fun each(f: (Map<*, *>) -> Unit) {
        when (skip()) {
            '['.code -> items { (value(1) as? Map<*, *>)?.let(f) }
            '{'.code -> members { (value(1) as? Map<*, *>)?.let(f) }
            else -> value()
        }
    }

    private inline fun members(f: (String) -> Unit) {
        next()
        if (skip() == '}'.code) { p++; return }
        while (true) {
            if (skip() != '"'.code) fail()
            val k = string()
            if (skip() != ':'.code) fail()
            p++
            f(k)
            when (skip()) { ','.code -> p++; '}'.code -> { p++; return }; else -> fail() }
        }
    }
    private inline fun items(f: () -> Unit) {
        next()
        if (skip() == ']'.code) { p++; return }
        while (true) {
            f()
            when (skip()) { ','.code -> p++; ']'.code -> { p++; return }; else -> fail() }
        }
    }
    private fun string(): String {
        next(); sb.setLength(0)
        while (true) {
            // the usual case: a run of plain letters inside the buffer
            var q = p
            while (q < n && buf[q] != '"' && buf[q] != '\\') q++
            sb.append(buf, p, q - p); p = q
            when (val c = next()) {
                '"' -> return sb.toString()
                '\\' -> when (val e = next()) {
                    'n' -> sb.append('\n'); 't' -> sb.append('\t'); 'r' -> sb.append('\r'); 'b' -> sb.append('\b'); 'f' -> sb.append('\u000C')
                    'u' -> { var v = 0; repeat(4) { val d = Character.digit(next(), 16); if (d < 0) fail(); v = v * 16 + d }; sb.append(v.toChar()) }
                    else -> sb.append(e)
                }
                else -> sb.append(c)
            }
        }
    }
    private fun number(): Any {
        sb.setLength(0)
        while (true) { val c = peek(); if (c in 48..57 || c == '-'.code || c == '+'.code || c == '.'.code || c == 'e'.code || c == 'E'.code) { sb.append(c.toChar()); p++ } else break }
        val s = sb.toString()
        return s.toLongOrNull() ?: s.toDoubleOrNull() ?: fail()
    }
    private fun word(): Any? {
        sb.setLength(0)
        while (true) { val c = peek(); if (c in 97..122) { sb.append(c.toChar()); p++ } else break }
        return when (sb.toString()) { "true" -> true; "false" -> false; "null" -> null; else -> fail() }
    }
}

/** These servers send numbers as text, text as numbers, and "" or null for nothing. */
object Json {
    fun parse(input: InputStream): Any? = input.use { JsonReader(it).value() }

    fun string(v: Any?): String? = when (v) {
        is String -> v.trim().takeIf { it.isNotEmpty() && it != "null" }
        is Boolean -> if (v) "1" else "0"
        is Double -> if (v == Math.rint(v) && Math.abs(v) < 1e15) v.toLong().toString() else v.toString()
        is Number -> v.toString()
        else -> null
    }
    fun double(v: Any?): Double? = string(v)?.toDoubleOrNull()?.takeIf { it.isFinite() }
    fun long(v: Any?): Long? = double(v)?.takeIf { Math.abs(it) < 1e15 }?.toLong()
    fun int(v: Any?): Int? = long(v)?.takeIf { it in Int.MIN_VALUE..Int.MAX_VALUE }?.toInt()
    fun web(v: Any?): String? = string(v)?.takeIf { it.startsWith("http://") || it.startsWith("https://") }
    fun map(v: Any?): Map<*, *>? = v as? Map<*, *>
    fun list(v: Any?): List<Map<*, *>> = when (v) {
        is List<*> -> v.filterIsInstance<Map<*, *>>()
        is Map<*, *> -> v.values.filterIsInstance<Map<*, *>>()
        else -> emptyList()
    }
    fun base64(v: Any?): String? {
        val s = string(v) ?: return null
        val d = try { java.util.Base64.getDecoder().decode(s) } catch (e: IllegalArgumentException) { return s }
        return try {
            Charsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(d)).toString().trim().ifEmpty { null }
        } catch (e: java.nio.charset.CharacterCodingException) { s }
    }

    fun write(v: Any?): String = StringBuilder().also { put(it, v) }.toString()
    private fun put(b: StringBuilder, v: Any?) {
        when (v) {
            null -> b.append("null")
            is String -> {
                b.append('"')
                for (c in v) when {
                    c == '"' || c == '\\' -> b.append('\\').append(c)
                    c < ' ' -> b.append(String.format("\\u%04x", c.code))
                    else -> b.append(c)
                }
                b.append('"')
            }
            is Map<*, *> -> { b.append('{'); var first = true; for ((k, x) in v) if (x != null) { if (!first) b.append(','); first = false; put(b, k.toString()); b.append(':'); put(b, x) }; b.append('}') }
            is Iterable<*> -> { b.append('['); var first = true; for (x in v) { if (!first) b.append(','); first = false; put(b, x) }; b.append(']') }
            is Double -> b.append(if (v.isFinite()) v.toString() else "0")
            else -> b.append(v.toString())
        }
    }
}
