package club.geekpie.techpie.integrations.xiaomi

import java.lang.reflect.Method

/** Reflection is confined here because MIUI exposes no public form-factor API. */
internal class XiaomiMultiDisplayProbe(
    private val readFlag: (String) -> Boolean = ::readMiuiFlag,
) {
    fun isMiuiOrHyperOs(): Boolean = readFlag(IS_MIUI_OR_HYPER_OS)

    fun isFlipDevice(): Boolean = readFlag(IS_FLIP_DEVICE)

    fun isRearDevice(): Boolean = readFlag(IS_REAR_DEVICE)

    private companion object {
        const val IS_MIUI_OR_HYPER_OS = "isMiuiOrHyperOs"
        const val IS_FLIP_DEVICE = "isFlipDevice"
        const val IS_REAR_DEVICE = "isRearDevice"

        private val displayType: Class<*>? by lazy {
            try {
                Class.forName("miui.util.MiuiMultiDisplayTypeInfo")
            } catch (_: ReflectiveOperationException) {
                null
            } catch (_: SecurityException) {
                null
            } catch (_: LinkageError) {
                null
            }
        }
        private val flipMethod by lazy { method(IS_FLIP_DEVICE) }
        private val rearMethod by lazy { method(IS_REAR_DEVICE) }

        fun readMiuiFlag(name: String): Boolean = when (name) {
            IS_MIUI_OR_HYPER_OS -> displayType != null
            IS_FLIP_DEVICE -> invoke(flipMethod)
            IS_REAR_DEVICE -> invoke(rearMethod)
            else -> false
        }

        private fun method(name: String): Method? = try {
            displayType?.getMethod(name)
        } catch (_: ReflectiveOperationException) {
            null
        } catch (_: SecurityException) {
            null
        } catch (_: LinkageError) {
            null
        }

        private fun invoke(method: Method?): Boolean = try {
            method?.invoke(null) as? Boolean ?: false
        } catch (_: ReflectiveOperationException) {
            false
        } catch (_: SecurityException) {
            false
        } catch (_: LinkageError) {
            false
        }
    }
}
