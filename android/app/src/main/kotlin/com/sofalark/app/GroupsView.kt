package com.sofalark.app

import com.sofalark.app.tv.byRemote
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.core.Group
import com.sofalark.core.Kind
import com.sofalark.core.Regions

/** Which groups show, sorted by the country or language they begin with. A whole country goes with one tap. No code: that is what [LockView] is for. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable fun GroupsView() {
    val all = AppModel.openGroups; val kinds = Kind.entries.filter { k -> all.any { it.kind == k } }
    var kind by remember { mutableStateOf(kinds.firstOrNull() ?: Kind.LIVE) }; var typed by remember { mutableStateOf("") }
    var open by remember(kind) { mutableStateOf(emptySet<String>()) }
    // Sorting tens of thousands of titles anew waits until somebody is done here.
    DisposableEffect(Unit) { onDispose { AppModel.sortAgain() } }
    val here = remember(all, kind) { all.filter { it.kind == kind } }; val regions = remember(here) { Regions.of(here) }
    Page("Show or hide groups", Go::back, actions = { if (here.any { AppModel.isHidden(it) }) TextButton({ AppModel.hide(here, false) }) { Text("Show all", fontSize = 16.sp) } }) { p ->
        Column(Modifier.fillMaxSize().padding(p).imePadding()) {
            if (kinds.size > 1) Row(Modifier.padding(horizontal = 16.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (k in kinds) Jump(when (k) { Kind.LIVE -> "Live"; Kind.MOVIE -> "Movies"; Kind.SERIES -> "Series" }, k == kind) { kind = k }
            }
            OutlinedTextField(typed, { typed = it }, Modifier.byRemote().fillMaxWidth().padding(16.dp, 4.dp), placeholder = { Text("Find a group") }, singleLine = true, shape = CircleShape)
            LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(bottom = 16.dp)) {
                if (here.isEmpty()) item { Text("This source has no groups yet.", Modifier.padding(20.dp), color = Quiet) }
                if (regions.isEmpty() || typed.isNotBlank()) items(here.filter { it.name.contains(typed.trim(), true) }, { it.id }) { Tick(it, 8.dp) }
                else for (r in regions) {
                    item("region " + r.name) {
                        val gone = r.groups.count { AppModel.isHidden(it) }; val wide = r.name in open
                        Row(Modifier.fillMaxWidth().clickable(onClickLabel = if (wide) "Close" else "Open") { open = if (wide) open - r.name else open + r.name }.padding(start = 8.dp, end = 16.dp).heightIn(min = 54.dp), verticalAlignment = Alignment.CenterVertically) {
                            TriStateCheckbox(if (gone == 0) ToggleableState.On else if (gone == r.groups.size) ToggleableState.Off else ToggleableState.Indeterminate, { AppModel.hide(r.groups, gone == 0) },
                                Modifier.semantics { contentDescription = "All of ${r.name}" }, colors = CheckboxDefaults.colors(checkmarkColor = Night))
                            Text(r.name, Modifier.weight(1f), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                            Small(if (gone == 0) "${r.groups.size}" else "${r.groups.size - gone} of ${r.groups.size}")
                            Icon(if (wide) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null, Modifier.padding(start = 8.dp), tint = Quiet)
                        }
                    }
                    if (r.name in open) items(r.groups, { it.id }) { Tick(it, 32.dp) }
                }
            }
        }
    }
}
@Composable private fun Tick(g: Group, inset: androidx.compose.ui.unit.Dp) {
    val on = !AppModel.isHidden(g)
    Row(Modifier.fillMaxWidth().clickable { AppModel.hide(listOf(g), on) }.padding(start = inset, end = 16.dp).heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
        Checkbox(on, { AppModel.hide(listOf(g), on) }, colors = CheckboxDefaults.colors(checkmarkColor = Night)); Text(g.name, fontSize = 16.sp)
    }
}
