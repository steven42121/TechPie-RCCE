package club.geekpie.techpie.integrations.xiaomi

import android.content.Context
import com.xzakota.hyper.notification.focus.util.FocusUtils

/** Vendor capability/authorization reads only; the host owns API guards and caching. */
internal class XiaomiFocusCapabilities(context: Context) {
    private val appContext = context.applicationContext

    fun isIslandLikely(): Boolean = runCatching {
        FocusUtils.getFocusProtocolVersion(appContext) >= 3 || FocusUtils.isSupportIsland()
    }.getOrDefault(false)

    fun hasIslandPermission(): Boolean =
        runCatching { FocusUtils.hasFocusPermission(appContext) }.getOrDefault(false)
}
