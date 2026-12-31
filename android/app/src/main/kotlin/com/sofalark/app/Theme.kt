package com.sofalark.app

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImagePainter
import coil.compose.rememberAsyncImagePainter
import coil.request.ImageRequest

// Sofalark's colours come from its mark: a yellow lark in sunglasses on a green couch, with a coral beak.
val Night = Color(0xFF071A18)   // behind everything
val Velvet = Color(0xFF0F5F50)  // raised surfaces that matter
val Panel = Color(0xFF0D302B)   // rows, posters without a picture
val Lark = Color(0xFFFFC21F)    // what can be tapped or is on now
val Beak = Color(0xFFFF6A42)    // live, warnings
val Quiet = Color(0xFFA6C8BE)   // second-line text

@OptIn(ExperimentalMaterial3Api::class)
@Composable fun SofalarkTheme(content: @Composable () -> Unit) = MaterialTheme(
    colorScheme = darkColorScheme(primary = Lark, onPrimary = Night, secondary = Velvet, onSecondary = Color.White, secondaryContainer = Velvet, onSecondaryContainer = Color.White,
        background = Night, onBackground = Color.White, surface = Night, onSurface = Color.White, surfaceVariant = Panel, onSurfaceVariant = Quiet, surfaceContainer = Panel,
        surfaceContainerLow = Panel, surfaceContainerHigh = Panel, surfaceContainerHighest = Panel, surfaceTint = Color.Transparent, error = Beak, onError = Night, outline = Quiet, outlineVariant = Color(0xFF1D4A42), tertiary = Lark),
    // Dialogs and menus have windows of their own, where the TV's ring doesn't reach: there the thing itself is tinted.
    content = { Surface(color = Night, contentColor = Color.White) { if (com.sofalark.app.tv.onTV) CompositionLocalProvider(androidx.compose.ui.platform.LocalDensity provides androidx.compose.ui.platform.LocalDensity.current.let { androidx.compose.ui.unit.Density(it.density * com.sofalark.app.tv.Scale.chosen.factor, it.fontScale) }, LocalRippleConfiguration provides RippleConfiguration(Color.White, androidx.compose.material.ripple.RippleAlpha(.16f, .18f, .08f, .24f)), content = content) else content() } })

@Composable fun LarkButton(text: String, icon: ImageVector? = null, strong: Boolean = true, enabled: Boolean = true, busy: Boolean = false, modifier: Modifier = Modifier, onClick: () -> Unit) =
    Button({ if (!busy) onClick() }, modifier.fillMaxWidth().heightIn(min = 52.dp), enabled = enabled && (!busy || com.sofalark.app.tv.onTV), // a disabled button loses the remote shape = CircleShape,
        colors = ButtonDefaults.buttonColors(containerColor = if (strong) Lark else Velvet, contentColor = if (strong) Night else Color.White)) {
        if (busy) CircularProgressIndicator(Modifier.size(22.dp), color = Lark, strokeWidth = 2.5.dp)
        else {
            if (icon != null) { Icon(icon, null, Modifier.size(22.dp)); Spacer(Modifier.width(8.dp)) }
            Text(text, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        }
    }

@Composable fun Small(text: String, color: Color = Quiet, modifier: Modifier = Modifier, lines: Int = Int.MAX_VALUE, align: TextAlign? = null) =
    Text(text, modifier, color = color, fontSize = 13.sp, lineHeight = 18.sp, maxLines = lines, overflow = TextOverflow.Ellipsis, textAlign = align)

/** An empty place, with the lark and one thing to do about it. */
@Composable fun EmptyPlace(title: String, text: String) = Column(Modifier.fillMaxWidth().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
    Image(painterResource(R.drawable.lark), null, Modifier.size(130.dp))
    Text(title, fontSize = 20.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
    Text(text, Modifier.widthIn(max = 320.dp), color = Quiet, fontSize = 15.sp, textAlign = TextAlign.Center)
}

@Composable fun Waiting(text: String? = null, modifier: Modifier = Modifier) = Column(modifier.fillMaxWidth().padding(48.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
    CircularProgressIndicator(color = Lark)
    if (text != null) Text(text, color = Quiet, textAlign = TextAlign.Center)
}

/** A poster or a channel's logo; its name until the picture is there, or when there is none. */
/** Services send posters in a size for a big page. The same picture is there in a size that fits, a third as heavy. */
private fun lighter(a: String) = if ("image.tmdb.org/t/p/" in a) a.replace("/w600_and_h900_bestv2/", "/w342/").replace("/original/", "/w780/") else a
@Composable fun Picture(address: String?, fallback: String, modifier: Modifier = Modifier, fill: Boolean = true, corner: Dp = 8.dp, pad: Dp = 0.dp) {
    Box(modifier.background(Panel, RoundedCornerShape(corner)).clip(RoundedCornerShape(corner)).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
        val c = androidx.compose.ui.platform.LocalContext.current
        val scale = if (fill) ContentScale.Crop else ContentScale.Fit
        val p = if (address == null) null else rememberAsyncImagePainter(remember(address) { ImageRequest.Builder(c).data(lighter(address)).build() }, contentScale = scale)
        if (p == null || p.state !is AsyncImagePainter.State.Success) Text(fallback, Modifier.padding(6.dp), color = Quiet, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 4, overflow = TextOverflow.Ellipsis)
        if (p != null) Image(p, null, Modifier.fillMaxSize().padding(pad), contentScale = scale)
    }
}

/** Where a film stands, and a finger's way to another place in it. All from 0 to 1. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable fun TimeBar(at: Float, loaded: Float, on: Boolean, modifier: Modifier, move: (Float) -> Unit, done: (Float) -> Unit) {
    var last by remember { mutableFloatStateOf(0f) }
    Slider(at.coerceIn(0f, 1f), { last = it; move(it) }, modifier, enabled = on, onValueChangeFinished = { done(last) },
        thumb = { Box(Modifier.size(18.dp).background(Lark, CircleShape)) },
        track = { Box(Modifier.fillMaxWidth().height(5.dp).clip(CircleShape).background(Color.White.copy(alpha = .25f))) {
            Box(Modifier.fillMaxHeight().fillMaxWidth(loaded.coerceIn(0f, 1f)).background(Color.White.copy(alpha = .3f))); Box(Modifier.fillMaxHeight().fillMaxWidth(at.coerceIn(0f, 1f)).background(Lark))
        } })
}

/** A page over the tabs, with a way back. */
@Composable fun Page(title: String, close: () -> Unit, cross: Boolean = false, actions: @Composable RowScope.() -> Unit = {}, bottom: @Composable () -> Unit = {}, content: @Composable (PaddingValues) -> Unit) =
    if (com.sofalark.app.tv.onTV) TvPage(title, actions, bottom, content) else PhonePage(title, close, cross, actions, bottom, content)

/** The remote has a Back key, so there is none here; nobody reads lines as wide as a TV. */
@Composable private fun TvPage(title: String, actions: @Composable RowScope.() -> Unit, bottom: @Composable () -> Unit, content: @Composable (PaddingValues) -> Unit) = Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
    Column(Modifier.widthIn(max = 620.dp).fillMaxSize().padding(top = 18.dp)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp), verticalAlignment = Alignment.CenterVertically) { Text(title, Modifier.weight(1f), fontSize = 26.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis); actions() }
        Box(Modifier.weight(1f)) { content(PaddingValues(bottom = 28.dp)) }
        bottom()
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun PhonePage(title: String, close: () -> Unit, cross: Boolean, actions: @Composable RowScope.() -> Unit, bottom: @Composable () -> Unit, content: @Composable (PaddingValues) -> Unit) =
    Scaffold(containerColor = Night, contentWindowInsets = WindowInsets.safeDrawing, bottomBar = bottom, topBar = {
        TopAppBar(title = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold, fontSize = 19.sp) },
            navigationIcon = { IconButton(close) { Icon(if (cross) Icons.Rounded.Close else Icons.AutoMirrored.Rounded.ArrowBack, if (cross) "Close" else "Back") } },
            actions = actions, colors = TopAppBarDefaults.topAppBarColors(containerColor = Night, scrolledContainerColor = Night, actionIconContentColor = Lark))
    }, content = content)
