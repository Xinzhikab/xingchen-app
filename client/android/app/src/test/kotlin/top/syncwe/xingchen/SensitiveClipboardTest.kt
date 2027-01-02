package top.syncwe.xingchen

import android.content.ClipDescription
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SensitiveClipboardTest {
    @Test fun copySensitiveTextMarksAndroid13AndNewerOnly() {
        val flags = mutableListOf<String?>()
        for (sdk in listOf(24, 32, 33, 36)) {
            assertTrue(copySensitiveText("sample", sdk) { text, flag ->
                assertEquals("sample", text)
                flags.add(flag)
            })
        }
        val sensitive = ClipDescription.EXTRA_IS_SENSITIVE
        assertEquals(listOf(null, null, sensitive, sensitive), flags)
    }

    @Test fun copySensitiveTextRejectsBlankInputAndHandlesClipboardFailure() {
        var writes = 0
        for (value in listOf(null, "", " ")) {
            assertFalse(copySensitiveText(value, 33) { _, _ -> writes++ })
        }
        assertEquals(0, writes)
        assertFalse(copySensitiveText("sample", 33) { _, _ -> throw SecurityException() })
    }
}
