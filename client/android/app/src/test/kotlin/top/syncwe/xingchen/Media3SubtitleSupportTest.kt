package top.syncwe.xingchen

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class Media3SubtitleSupportTest {
    private data class Group(val text: Boolean, val tracks: List<Media3SubtitleTrack>)
    private val groups = listOf(
        Group(false, listOf(Media3SubtitleTrack(label = "Video"))),
        Group(true, listOf(Media3SubtitleTrack(label = "English", supported = true))),
        Group(false, listOf(Media3SubtitleTrack(label = "Audio"))),
        Group(true, listOf(Media3SubtitleTrack(selected = true), Media3SubtitleTrack()))
    )

    private fun selection(enabled: Boolean?, groupIndex: Number?, trackIndex: Number?) =
        media3SubtitleSelection(enabled, groupIndex, trackIndex, groups, { it.text }, { it.tracks.size })

    private fun tracks(input: List<Group>) =
        media3SubtitleTracks(input, { it.text }, { it.tracks.size }) { group, index -> group.tracks[index] }

    @Test fun defaultsAndNonFiniteValuesAreSafe() {
        val defaults = Media3SubtitleStyle(1.0f, 0.08f, 0.45f)
        assertEquals(defaults, media3SubtitleStyle())
        assertEquals(defaults, media3SubtitleStyle(Float.NaN, Double.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY))
        val saved = Media3SubtitleStyle(1.5f, 0.12f, 0.6f)
        assertEquals(saved, media3SubtitleStyle(fallback = saved))
        assertEquals(saved, media3SubtitleStyle(Double.NaN, Float.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY, saved))
        assertEquals(saved.copy(fontScale = 1.2f), media3SubtitleStyle(fontScale = 1.2, fallback = saved))
    }

    @Test fun styleValuesClampAtBothBoundsAndAcceptNumbers() {
        assertEquals(Media3SubtitleStyle(0.6f, 0.02f, 0.0f), media3SubtitleStyle(-1, -10L, -0.5))
        assertEquals(Media3SubtitleStyle(2.0f, 0.30f, 0.9f), media3SubtitleStyle(3L, 1.0, 2))
        for (style in listOf(Media3SubtitleStyle(0.6f, 0.02f, 0.0f), Media3SubtitleStyle(2.0f, 0.30f, 0.9f))) {
            assertEquals(style, media3SubtitleStyle(style.fontScale, style.bottomPaddingFraction, style.backgroundOpacity))
        }
    }

    @Test fun mappedTracksKeepActualGroupIndicesAndSelectionSupportFlags() {
        val result = tracks(groups)
        assertEquals(3, result.size)
        assertEquals(mapOf(
            "id" to "1:0", "groupIndex" to 1, "trackIndex" to 0, "label" to "English",
            "language" to "", "mimeType" to "", "selected" to false, "supported" to true
        ), result[0])
        assertEquals("3:0", result[1]["id"])
        assertEquals(true, result[1]["selected"])
        assertEquals(false, result[1]["supported"])
        assertEquals("3:1", result[2]["id"])
        assertEquals(Media3SubtitleSelection(3, 1), selection(true, 3, 1))
        assertEquals(Media3SubtitleSelection(1, 0), selection(true, 1L, 0.0))
    }

    @Test fun metadataRemovesControlsAndBoundsEveryString() {
        val result = tracks(listOf(Group(true, listOf(Media3SubtitleTrack(
            label = "\u0000中\n文\t\u007f\u0085\u202e" + "字".repeat(100),
            language = "en\r\u0000" + "x".repeat(40),
            mimeType = "text/\u0001\n" + "s".repeat(80)
        ))))).single()
        assertEquals("中文" + "字".repeat(94), result["label"])
        assertEquals("en" + "x".repeat(30), result["language"])
        assertEquals("text/" + "s".repeat(59), result["mimeType"])
        assertEquals("", cleanMedia3SubtitleText(null, 96))
        assertEquals("", cleanMedia3SubtitleText(" \n\t\u0000 ", 96))
    }

    @Test fun trackSnapshotStopsAt64WithoutReadingRemainingTracks() {
        var reads = 0
        val result = media3SubtitleTracks(listOf(false, true, false, true), { it }, { 40 }) { _, _ ->
            reads++
            Media3SubtitleTrack()
        }
        assertEquals(64, result.size)
        assertEquals(64, reads)
        assertEquals("1:0", result.first()["id"])
        assertEquals("3:23", result.last()["id"])
        assertEquals(emptyList<Map<String, Any?>>(), tracks(emptyList()))
        assertEquals(emptyList<Map<String, Any?>>(), tracks(listOf(Group(false, groups[0].tracks))))
    }

    @Test fun disabledRequestsAlwaysClearTheSelectionRegardlessOfIndices() {
        for (enabled in listOf(false, null)) {
            assertNull(selection(enabled, 1, 0))
            assertNull(selection(enabled, null, null))
            assertNull(selection(enabled, 3, 1))
        }
    }

    @Test fun invalidIndicesAndNonTextGroupsDisableInsteadOfSelecting() {
        for ((group, track) in listOf(
            null to 0, 1 to null, -1 to 0, 1 to -1,
            4 to 0, 1 to 1, 3 to 2, 0 to 0, 2 to 0,
            1.5 to 0, 1 to 0.5, Double.NaN to 0, 1 to Float.POSITIVE_INFINITY,
            Long.MAX_VALUE to 0, 1 to Long.MAX_VALUE, 4294967297L to 0
        )) assertNull(selection(true, group, track))
        assertNull(media3SubtitleSelection(true, 0, 0, listOf(Group(true, emptyList())),
            { it.text }, { it.tracks.size }))
        assertNull(media3SubtitleSelection(true, 0, 0, emptyList<Group>(), { it.text }, { it.tracks.size }))
        // Unsupported metadata remains selectable: ExoPlayer decides renderer support.
        assertFalse(groups[3].tracks[1].supported)
        assertEquals(Media3SubtitleSelection(3, 1), selection(true, 3, 1))
    }
}
