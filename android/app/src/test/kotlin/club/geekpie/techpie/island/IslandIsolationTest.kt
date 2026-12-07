package club.geekpie.techpie.island

import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import androidx.core.app.NotificationCompat
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [27, 35], application = Application::class)
class IslandIsolationTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()

    @Test
    fun plainNotificationsKeepChannelPrivacyExpiryAndCancellation() {
        val manager = context.getSystemService(NotificationManager::class.java)
        val factory = IslandNotificationFactory(context, FocusSequenceStore(context))
        val expires = System.currentTimeMillis() + 60_000L
        val frame = IslandFrame("class", "Private course", "Room 2", "Next", "Detail", expires)
        val notification = factory.build(frame, IslandBackend.PLAIN, IslandNotificationFactory.NOTIFICATION_ID)

        assertEquals("schedule_island", notification.channelId)
        assertEquals(Notification.VISIBILITY_PRIVATE, notification.visibility)
        assertNotNull(notification.publicVersion)
        assertFalse(notification.publicVersion.extras.toString().contains("Private course"))
        assertTrue(notification.timeoutAfter in 1L..60_000L)
        assertEquals("Private course", notification.extras.getCharSequence(Notification.EXTRA_TITLE))
        assertTrue(notification.flags and Notification.FLAG_ONGOING_EVENT != 0)
        assertEquals(NotificationManager.IMPORTANCE_HIGH, manager.getNotificationChannel("schedule_island").importance)
        assertFalse(manager.getNotificationChannel("schedule_island").shouldVibrate())
        assertNull(manager.getNotificationChannel("schedule_island").sound)

        factory.updateFrame(frame, IslandBackend.PLAIN, IslandNotificationFactory.NOTIFICATION_ID)
        assertNotNull(shadowOf(manager).getNotification(IslandNotificationFactory.NOTIFICATION_ID))
        factory.cancel(IslandNotificationFactory.NOTIFICATION_ID)
        assertNull(shadowOf(manager).getNotification(IslandNotificationFactory.NOTIFICATION_ID))
        // The ordinary path never allocates a HyperOS sequence.
        assertTrue(context.getSharedPreferences("island_focus_seq", 0).all.isEmpty())
    }

    @Test
    fun unavailableFocusSdkAndPermissionFallBackWithoutEnablingHyperOs() {
        val probe = IslandCapabilityProbe(context)
        val first = probe.snapshot()
        val refreshed = probe.refresh()
        assertFalse(first.islandGranted)
        assertFalse(refreshed.islandGranted)
        assertNotEquals(IslandBackend.HYPER_ISLAND, first.backend)
        assertNotEquals(IslandBackend.HYPER_ISLAND, refreshed.backend)
    }

    @Test
    @Config(sdk = [24, 26])
    fun oldAndroidUsesPlainNotificationsAndDoesNotLoadHyperOsTemplate() {
        val probe = IslandCapabilityProbe(context).snapshot()
        assertEquals(IslandBackend.PLAIN, probe.backend)
        assertFalse(probe.islandLikely)
        assertFalse(probe.liveUpdateAvailable)
        val factory = IslandNotificationFactory(context, FocusSequenceStore(context))
        val notification = factory.build(
            IslandFrame("class", "Course", null, "Soon", null, null),
            probe.backend,
            IslandNotificationFactory.NOTIFICATION_ID,
        )
        assertEquals(Notification.VISIBILITY_PRIVATE, notification.visibility)
        assertTrue(context.getSharedPreferences("island_focus_seq", 0).all.isEmpty())
    }

    @Test
    fun twoEngineFactoriesReadExistingFocusSequenceKeys() {
        val id = IslandNotificationFactory.NOTIFICATION_ID
        val existing = System.currentTimeMillis() + 100_000L
        val prefs = context.getSharedPreferences("island_focus_seq", 0)
        prefs.edit().putLong("seq_$id", existing).commit()
        val firstStore = FocusSequenceStore(context)
        val secondStore = FocusSequenceStore(context)
        val first = firstStore.next(id, existing - 1L)
        val second = secondStore.next(id, existing - 1L)

        assertEquals(existing + 1L, first)
        assertEquals(first + 1L, second)
        assertEquals(existing, prefs.getLong("seq_$id", 0L))

        val advanced = secondStore.next(id, existing + 40_000L)
        assertEquals(advanced, prefs.getLong("seq_$id", 0L))
        assertEquals(advanced + 1L, firstStore.next(id, existing - 1L))
    }
}
