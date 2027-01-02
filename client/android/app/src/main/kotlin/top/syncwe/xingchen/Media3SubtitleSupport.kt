package top.syncwe.xingchen

internal data class Media3SubtitleStyle(
    val fontScale: Float = 1.0f,
    val bottomPaddingFraction: Float = 0.08f,
    val backgroundOpacity: Float = 0.45f
)

/** Missing/non-finite values retain the last style (the defaults during open). */
internal fun media3SubtitleStyle(
    fontScale: Number? = null,
    bottomPaddingFraction: Number? = null,
    backgroundOpacity: Number? = null,
    fallback: Media3SubtitleStyle = Media3SubtitleStyle()
): Media3SubtitleStyle {
    fun bounded(value: Number?, default: Float, min: Float, max: Float): Float =
        value?.toFloat()?.takeIf { it.isFinite() }?.coerceIn(min, max) ?: default
    return Media3SubtitleStyle(
        bounded(fontScale, fallback.fontScale, 0.6f, 2.0f),
        bounded(bottomPaddingFraction, fallback.bottomPaddingFraction, 0.02f, 0.30f),
        bounded(backgroundOpacity, fallback.backgroundOpacity, 0.0f, 0.9f)
    )
}

internal fun cleanMedia3SubtitleText(value: String?, limit: Int): String =
    value.orEmpty().asSequence()
        .filterNot { it.isISOControl() || Character.getType(it) == Character.FORMAT.toInt() }
        .take(limit).joinToString("").trim()

internal data class Media3SubtitleTrack(
    val label: String? = null,
    val language: String? = null,
    val mimeType: String? = null,
    val selected: Boolean = false,
    val supported: Boolean = false
)

/** Keep original group indices and stop reading at the event size limit. */
internal fun <T> media3SubtitleTracks(
    groups: List<T>,
    isText: (T) -> Boolean,
    trackCount: (T) -> Int,
    track: (T, Int) -> Media3SubtitleTrack
): List<Map<String, Any?>> {
    val result = mutableListOf<Map<String, Any?>>()
    for ((groupIndex, group) in groups.withIndex()) {
        if (!isText(group)) continue
        for (trackIndex in 0 until trackCount(group)) {
            if (result.size >= 64) return result
            val item = track(group, trackIndex)
            result.add(mapOf(
                "id" to "$groupIndex:$trackIndex",
                "groupIndex" to groupIndex,
                "trackIndex" to trackIndex,
                "label" to cleanMedia3SubtitleText(item.label, 96),
                "language" to cleanMedia3SubtitleText(item.language, 32),
                "mimeType" to cleanMedia3SubtitleText(item.mimeType, 64),
                "selected" to item.selected,
                "supported" to item.supported
            ))
        }
    }
    return result
}

internal data class Media3SubtitleSelection(val groupIndex: Int, val trackIndex: Int)

/** Null means disable text and clear all text overrides, including malformed requests. */
internal fun <T> media3SubtitleSelection(
    enabled: Boolean?, groupIndex: Number?, trackIndex: Number?, groups: List<T>,
    isText: (T) -> Boolean, trackCount: (T) -> Int
): Media3SubtitleSelection? {
    fun index(value: Number?): Int? {
        val number = value?.toDouble() ?: return null
        if (!number.isFinite() || number < 0 || number > Int.MAX_VALUE || number % 1.0 != 0.0) return null
        return number.toInt()
    }
    if (enabled != true) return null
    val groupId = index(groupIndex) ?: return null
    val trackId = index(trackIndex) ?: return null
    val group = groups.getOrNull(groupId) ?: return null
    if (!isText(group) || trackId >= trackCount(group)) return null
    return Media3SubtitleSelection(groupId, trackId)
}
