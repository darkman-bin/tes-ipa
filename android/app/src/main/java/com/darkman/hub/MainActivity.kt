package com.darkman.hub

import android.content.Context
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

// Shared helpers (mirror of Core.swift)
object Prefs {
    lateinit var ctx: Context
    private val p get() = ctx.getSharedPreferences("hub", Context.MODE_PRIVATE)
    fun string(k: String, d: String = "") = p.getString(k, d) ?: d
    fun setString(k: String, v: String) = p.edit().putString(k, v).apply()
}

var isArabic by mutableStateOf(true)
fun T(ar: String, en: String) = if (isArabic) ar else en

object Palette {
    val colors = listOf(
        Color(0xFF7C5CFF), Color(0xFF2F80ED), Color(0xFF27AE60), Color(0xFFF2994A),
        Color(0xFFEB5757), Color(0xFF9B51E0), Color(0xFF00B8D9), Color(0xFFF2C94C)
    )
    fun color(i: Int) = colors[((i % 8) + 8) % 8]
}

fun Modifier.glass(radius: Int = 20) = this
    .background(Color.White.copy(alpha = 0.08f), RoundedCornerShape(radius.dp))
    .border(1.dp, Color.White.copy(alpha = 0.15f), RoundedCornerShape(radius.dp))

data class Tab(val id: String, val ar: String, val en: String, val icon: ImageVector)

val tabs = listOf(
    Tab("today", "اليوم", "Today", Icons.Filled.WbSunny),
    Tab("agent", "الوكيل", "Agent", Icons.Filled.AutoAwesome),
    Tab("apis", "الـAPIs", "APIs", Icons.Filled.Api),
    Tab("tools", "الأدوات", "Tools", Icons.Filled.Build),
    Tab("settings", "الإعدادات", "Settings", Icons.Filled.Settings)
)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Prefs.ctx = applicationContext
        isArabic = Prefs.string("lang", "ar") == "ar"
        setContent { HubApp() }
    }
}

@Composable
fun HubApp() {
    var current by remember { mutableStateOf("today") }
    val accent = Palette.color(0)
    val dir = if (isArabic) LayoutDirection.Rtl else LayoutDirection.Ltr
    CompositionLocalProvider(LocalLayoutDirection provides dir) {
        MaterialTheme(colorScheme = darkColorScheme(primary = accent)) {
            Box(
                Modifier.fillMaxSize().background(
                    Brush.verticalGradient(listOf(Color(0xFF14102B), Color(0xFF05050A)))
                )
            ) {
                Scaffold(
                    containerColor = Color.Transparent,
                    bottomBar = {
                        NavigationBar(containerColor = Color.Black.copy(alpha = 0.5f)) {
                            tabs.forEach { t ->
                                NavigationBarItem(
                                    selected = current == t.id,
                                    onClick = { current = t.id },
                                    icon = { Icon(t.icon, null) },
                                    label = { Text(T(t.ar, t.en)) }
                                )
                            }
                        }
                    }
                ) { pad ->
                    Box(Modifier.padding(pad).padding(16.dp)) {
                        when (current) {
                            "settings" -> SettingsScreen()
                            else -> Placeholder(tabs.first { it.id == current })
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun Placeholder(t: Tab) {
    Column(Modifier.fillMaxWidth()) {
        Text(T(t.ar, t.en), color = Color.White, fontSize = 30.sp)
        Spacer(Modifier.height(16.dp))
        Box(Modifier.fillMaxWidth().glass().padding(20.dp)) {
            Text(T("قريباً في نسخة أندرويد", "Coming soon on Android"), color = Color.White.copy(alpha = 0.7f))
        }
    }
}

@Composable
fun SettingsScreen() {
    Column(Modifier.fillMaxWidth()) {
        Text(T("الإعدادات", "Settings"), color = Color.White, fontSize = 30.sp)
        Spacer(Modifier.height(16.dp))
        Row(
            Modifier.fillMaxWidth().glass().padding(16.dp),
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Text(T("اللغة: العربية", "Language: English"), color = Color.White)
            TextButton(onClick = {
                isArabic = !isArabic
                Prefs.setString("lang", if (isArabic) "ar" else "en")
            }) { Text(T("English", "العربية")) }
        }
    }
}
