package com.sofalark.app

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sofalark.app.tv.byRemote
import com.sofalark.core.Account
import kotlinx.coroutines.launch

/** Who's watching: the household's profiles, each with its own favourites and place in what's playing, synced across a
 *  person's devices. Picking one here is the "Who's watching?" choice; a new device starts with none chosen. */
@Composable fun ProfilesView(launch: Boolean = false, onSkip: () -> Unit = {}) {
    val scope = rememberCoroutineScope()
    var adding by remember { mutableStateOf(false) }
    var renaming by remember { mutableStateOf<Account.Profile?>(null) }
    var name by remember { mutableStateOf("") }
    LaunchedEffect(Unit) { Pro.loadProfiles() }
    Page(if (launch) "Who's watching?" else "Profiles", if (launch) onSkip else Go::back, cross = launch) { p ->
        LazyColumn(Modifier.fillMaxSize().padding(p), contentPadding = PaddingValues(vertical = 8.dp)) {
            items(Pro.profiles, { it.id }) { pr ->
                val on = pr.id == Pro.profile
                Row(Modifier.fillMaxWidth().clickable { Pro.choose(pr.id) }.padding(horizontal = 20.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Person, null, tint = if (on) Lark else Quiet)
                    Text(pr.name, Modifier.weight(1f).padding(start = 12.dp), fontSize = 16.sp, fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal)
                    if (on) Icon(Icons.Rounded.Check, "Chosen", tint = Lark, modifier = Modifier.padding(end = 4.dp))
                    IconButton({ name = pr.name; renaming = pr }) { Icon(Icons.Rounded.Edit, "Rename") }
                    IconButton({ scope.launch { Pro.removeProfile(pr.id) } }) { Icon(Icons.Rounded.Delete, "Remove", tint = Beak) }
                }
            }
            if (Pro.profiles.isEmpty()) item { Text("No profiles yet.", Modifier.padding(20.dp), color = Quiet) }
            if (Pro.profiles.size < 8) item {
                Row(Modifier.fillMaxWidth().clickable { name = ""; adding = true }.padding(horizontal = 20.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Add, null, tint = Lark)
                    Text("Add a profile", Modifier.padding(start = 12.dp), fontSize = 16.sp, color = Lark)
                }
            }
            item { Text("Each profile keeps its own favourites and place in what you're watching, synced across your devices. A new device asks which profile it is, so no one writes over anyone else.", Modifier.padding(20.dp), color = Quiet, fontSize = 13.sp) }
        }
    }
    if (adding) NameDialog("New profile", name, { name = it }, { adding = false }) { val n = name.trim(); if (n.isNotEmpty()) scope.launch { Pro.createProfile(n) }; adding = false }
    renaming?.let { pr -> NameDialog("Rename profile", name, { name = it }, { renaming = null }) { val n = name.trim(); if (n.isNotEmpty()) scope.launch { Pro.renameProfile(pr.id, n) }; renaming = null } }
}

@Composable private fun NameDialog(title: String, value: String, onChange: (String) -> Unit, onCancel: () -> Unit, onDone: () -> Unit) {
    AlertDialog(onCancel, confirmButton = { TextButton(onDone) { Text("Save") } }, dismissButton = { TextButton(onCancel) { Text("Cancel") } }, containerColor = Panel,
        title = { Text(title) }, text = { OutlinedTextField(value, onChange, Modifier.byRemote().fillMaxWidth(), placeholder = { Text("Name") }, singleLine = true, shape = CircleShape) })
}
