package com.sofalark.app.player

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.sofalark.app.prefs
import java.util.Locale

/** Which sound plays first in a video that has several. Another one can be chosen in the player. */
enum class Sound(val word: String) {
    ENGLISH("English"), PHONE("The ${com.sofalark.app.tv.device}'s language"), FILE("As the video says");
    /** null: the video's own choice. */
    val language: String? get() = when (this) { ENGLISH -> "en"; PHONE -> Locale.getDefault().language; FILE -> null }

    companion object {
        private var kept by mutableStateOf(entries.firstOrNull { it.name == prefs.getString("sound", null) } ?: ENGLISH)
        var chosen: Sound get() = kept; set(s) { kept = s; prefs.edit().putString("sound", s.name).apply() }
    }
}
