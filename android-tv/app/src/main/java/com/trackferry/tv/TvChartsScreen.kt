package com.trackferry.tv

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Text
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal enum class ChartShow(val label: String) { All("全榜"), Library("只看曲库有的"), Plays("只看能放的") }

/** 榜单页记住的东西：离开再回来还在原来那张榜、原来那一行。 */
internal class TvChartsState {
    var platforms by mutableStateOf<List<ChartPlatform>?>(null)
    var platform by mutableStateOf("netease")
    var chart by mutableStateOf("")
    var page by mutableStateOf<ChartPage?>(null)
    var loaded: String? = null
    val counts = mutableStateMapOf<String, Map<String, Int>>()
    var show by mutableStateOf(ChartShow.All)
    var focused by mutableStateOf(0)
}

/**
 * 榜单：和网页的「榜单」页同一份。上面一行挑平台，下一行挑榜，再往下是整张榜；
 * 遥控器从上往下按，就是平台 → 榜单 → 一首首歌。
 * 点一首，从这首起按榜上的名次往下放（只放放得了的），不接随机；放不了的点了去在线搜。
 */
@Composable
internal fun TvChartsScreen(nas: NasConnection, state: TvChartsState, gutter: Dp, short: Boolean,
                            revoked: () -> Unit, play: (List<NasTrack>, Int) -> Unit, look: (String) -> Unit, saved: () -> Unit) {
    var error by remember { mutableStateOf("") }
    var retry by remember { mutableStateOf(0) }
    var saving by remember { mutableStateOf(false) }
    var said by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val firstFocus = remember { FocusRequester() }
    val list = rememberLazyListState()

    fun fail(e: Exception, what: String) {
        if (e is TvHttpError && e.status == 401) revoked() else error = e.tvMessage(what)
    }
    LaunchedEffect(nas, retry) {
        if (state.platforms != null) return@LaunchedEffect
        try {
            val ps = withContext(Dispatchers.IO) { nas.charts() }
            state.platforms = ps
            if (ps.none { it.key == state.platform }) state.platform = ps.firstOrNull()?.key.orEmpty()
        } catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e, "暂时读不到榜单") }
    }
    val platforms = state.platforms
    val p = platforms?.firstOrNull { it.key == state.platform } ?: platforms?.firstOrNull()
    val charts = p?.charts.orEmpty()
    val key = if (charts.any { it.key == state.chart }) state.chart else charts.firstOrNull()?.key.orEmpty()
    val id = if (p != null && key.isNotEmpty()) "${p.key}/$key" else ""
    val title = charts.firstOrNull { it.key == key }?.title.orEmpty()

    // 每张榜曲库有几首：一个平台读一次
    LaunchedEffect(nas, p?.key) {
        val pk = p?.key ?: return@LaunchedEffect
        if (state.counts.containsKey(pk)) return@LaunchedEffect
        try { state.counts[pk] = withContext(Dispatchers.IO) { nas.chartCounts(pk) } }
        catch (e: CancellationException) { throw e } catch (_: Exception) { /* 数字没有也不耽误看榜 */ }
    }
    LaunchedEffect(nas, id, retry) {
        if (id.isEmpty() || state.loaded == id) return@LaunchedEffect
        state.page = null; error = ""; said = ""
        try {
            state.page = withContext(Dispatchers.IO) { nas.chart(p!!.key, key) }
            state.loaded = id
            state.focused = 0
            state.show = ChartShow.All
        } catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e, "暂时读不到$title") }
    }
    val page = state.page.takeIf { state.loaded == id }
    val rows = remember(page, state.show) {
        val all = page?.entries.orEmpty()
        when (state.show) {
            ChartShow.All -> all
            ChartShow.Library -> all.filter { it.state == "library" }
            ChartShow.Plays -> all.filter { it.playable != null }
        }
    }
    // 从这首起按名次往下放，放得了的才排进去
    fun playFrom(entry: ChartEntry?) {
        val ok = rows.filter { it.playable != null }
        if (ok.isEmpty()) return
        val start = if (entry == null) 0 else ok.indexOfFirst { it.rank == entry.rank }.coerceAtLeast(0)
        play(ok.mapNotNull { it.playable }, start)
    }
    LaunchedEffect(Unit) {
        withFrameNanos {}
        runCatching { firstFocus.requestFocus() }
    }
    LaunchedEffect(page) {
        if (page == null || state.focused == 0) return@LaunchedEffect
        list.scrollToItem(state.focused.coerceAtMost((rows.size - 1).coerceAtLeast(0)))
    }

    Column(Modifier.fillMaxSize().padding(horizontal = gutter), verticalArrangement = Arrangement.spacedBy(if (short) 6.dp else 10.dp)) {
        if (platforms != null) Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            platforms.forEachIndexed { i, x ->
                StageNav(x.name, TvGlyph.Discover, if (i == 0) Modifier.focusRequester(firstFocus) else Modifier, selected = x.key == p?.key) {
                    if (state.platform != x.key) { state.platform = x.key; state.chart = "" }
                }
            }
        }
        if (charts.isNotEmpty()) LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            items(charts, key = { it.key }) { c ->
                val mine = state.counts[p?.key]?.get(c.key) ?: 0
                StageNav(if (mine > 0) "${c.title} · 曲库 $mine" else c.title, TvGlyph.Queue, selected = c.key == key) { state.chart = c.key }
            }
        }
        when {
            error.isNotEmpty() -> Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(error, color = Accent, fontSize = 16.sp)
                TvButton("再试一次", primary = true) { error = ""; state.loaded = null; retry++ }
            }
            page == null -> Text(if (platforms == null) "正在读榜单…" else "正在读${p?.name.orEmpty()}$title…", color = Muted, fontSize = 16.sp)
            else -> {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("这 ${page.total} 首里，你的曲库有 ${page.library} 首" + if (page.online > 0) "，另有 ${page.online} 首在线能放" else "",
                            color = Ink, fontSize = if (short) 15.sp else 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(listOfNotNull(said.ifBlank { null },
                            if (p?.plays == false) "QQ 音乐的歌这里放不了：曲库没有的，按歌名到开着的平台上找" else null,
                            ago(page.synced)).joinToString("  ·  "),
                            color = Muted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    ChartShow.entries.forEach { s -> TvButton(s.label, selected = state.show == s) { state.show = s; state.focused = 0 } }
                    TvButton("按名次放", primary = true, enabled = rows.any { it.playable != null }) { playFrom(null) }
                    TvButton(if (saving) "正在存…" else "存成歌单", enabled = !saving) {
                        saving = true; said = ""
                        scope.launch {
                            try {
                                val (name, added) = withContext(Dispatchers.IO) { nas.saveChart(p!!.key, key) }
                                said = "存好了：歌单「$name」，$added 首"
                                saved()
                            } catch (e: CancellationException) { throw e }
                            catch (e: Exception) { if (e is TvHttpError && e.status == 401) revoked() else said = e.tvMessage("没存上") }
                            finally { saving = false }
                        }
                    }
                }
                if (rows.isEmpty()) Text(if (state.show == ChartShow.Library) "这张榜上的歌，曲库里一首都还没有。" else "没有。", color = Muted, fontSize = 16.sp)
                LazyColumn(state = list, modifier = Modifier.fillMaxSize().focusRestorer(), contentPadding = PaddingValues(vertical = 4.dp, horizontal = 4.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    itemsIndexed(rows, key = { _, e -> "${id}/${state.show}/${e.rank}" }) { i, e ->
                        ChartRow(nas, e, short, Modifier.onFocusChanged { if (it.isFocused) state.focused = i }) {
                            state.focused = i
                            if (e.playable != null) playFrom(e) else look("${e.title} ${e.artist}".trim())
                        }
                    }
                }
            }
        }
    }
}

private fun ago(ms: Long): String {
    if (ms <= 0) return "每半小时一读"
    val m = ((System.currentTimeMillis() - ms) / 60_000).toInt()
    return (if (m < 1) "刚刚" else if (m < 60) "$m 分钟前" else "${(m + 30) / 60} 小时前") + "读的 · 每半小时一读"
}

@Composable
private fun ChartRow(nas: NasConnection, e: ChartEntry, short: Boolean, modifier: Modifier, open: () -> Unit) {
    val bitmap = rememberSongArt(nas, e.track?.cover?.ifBlank { null } ?: e.cover, e.title, e.artist, e.album)
    val top = e.rank <= 3
    val mine = e.state == "library"
    Column(Modifier.fillMaxWidth()) {
        StageTile(modifier.fillMaxWidth(), quiet = true, onClick = open) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = if (short) 3.dp else 5.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                // 前三名的名次字最大，和网页一样
                Text(e.rank.toString().padStart(2, '0'), Modifier.width(44.dp), color = if (top) Accent else Muted,
                    fontSize = if (top) 24.sp else 16.sp, fontWeight = if (top) FontWeight.Bold else FontWeight.Medium, textAlign = TextAlign.End)
                FerryCover(e.title, bitmap, Modifier.size(if (short) 34.dp else 40.dp), radius = 7)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    // 曲库有的歌名标成金色，像网页那样一眼看出来
                    Text(e.title, color = if (mine) Gold else Ink.copy(alpha = if (e.playable == null) .6f else 1f),
                        fontSize = if (top) 18.sp else 16.sp, fontWeight = if (mine || top) FontWeight.SemiBold else FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(singers(e.artist).joinToString(" / ").ifBlank { "没有歌手信息" }, color = Muted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Text(when (e.state) { "library" -> "曲库有"; "online" -> if (e.byName) "按歌名找" else "在线"; else -> "放不了" },
                    color = when (e.state) { "library" -> Gold; "online" -> Teal; else -> Muted }, fontSize = 12.sp)
                val d = e.track?.duration?.takeIf { it > 0 } ?: e.duration
                Text(if (d > 0) clock(d) else "", Modifier.width(44.dp), color = Muted, fontSize = 12.sp, textAlign = TextAlign.End)
                StageIcon(if (e.playable == null) TvGlyph.Search else TvGlyph.Play, Modifier.size(14.dp), if (e.playable == null) Muted else Teal)
            }
        }
        Box(Modifier.fillMaxWidth().padding(horizontal = 8.dp).height(1.dp).background(Color.White.copy(alpha = .06f)))
    }
}

private val Gold = Color(0xFFE8C468)
