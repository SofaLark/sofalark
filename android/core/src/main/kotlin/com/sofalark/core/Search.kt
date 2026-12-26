package com.sofalark.core

import java.text.Normalizer

/** Finds titles by any of their words, whatever the accents. */
class Search(entries: List<Entry>) {
    private class Row(val text: String, val entry: Entry)
    private val rows = entries.map { Row(" " + fold(it.title), it) }

    /** Titles in which every typed word begins a word; those that begin with what was typed come first. */
    fun find(typed: String, limit: Int = 60): List<Entry> {
        val words = fold(typed).split(space).filter { it.isNotEmpty() }
        if (words.isEmpty()) return emptyList()
        val start = " " + words.joinToString(" ")
        val best = ArrayList<Entry>(); val rest = ArrayList<Entry>()
        for (r in rows) {
            if (!r.text.contains(words[0])) continue
            if (r.text.startsWith(start)) { best.add(r.entry); if (best.size >= limit) break }
            else if (rest.size < limit && words.all { begins(it, r.text) }) rest.add(r.entry)
        }
        return (best + rest).take(limit)
    }

    companion object {
        private val space = Regex("\\s+")
        private val marks = Regex("\\p{Mn}+")
        fun fold(s: String): String { val l = s.lowercase(); return if (l.all { it.code < 128 }) l else marks.replace(Normalizer.normalize(l, Normalizer.Form.NFKD), "") }
        private fun begins(word: String, text: String): Boolean {
            var i = text.indexOf(word)
            while (i >= 0) { if (i > 0 && !text[i - 1].isLetterOrDigit()) return true; i = text.indexOf(word, i + 1) }
            return false
        }
    }
}
