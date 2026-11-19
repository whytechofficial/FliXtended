package dev.beamlak.flixquest_v2.playback

import android.app.AutomaticZenRule
import android.app.NotificationManager
import android.app.UiModeManager
import android.content.ComponentName
import android.content.Context
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.service.notification.Condition
import android.service.notification.ZenPolicy
import android.util.Log

/** Own a separate rule; never overwrite the user's global DND policy or other modes. */
class StreamingDndController(private val context: Context) {
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val preferences = context.getSharedPreferences("streaming_dnd", Context.MODE_PRIVATE)
    private val sessions = mutableSetOf<Int>()
    private var foreground = false

    val supported: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            context.getSystemService(UiModeManager::class.java)?.currentModeType !=
                Configuration.UI_MODE_TYPE_TELEVISION

    val accessGranted: Boolean
        get() = supported && manager.isNotificationPolicyAccessGranted

    init {
        // Recover our own rule after a process death, without turning off the user's DND.
        if (accessGranted) updateRule(false)
    }

    fun setSessionActive(id: Int, active: Boolean) {
        if (active) sessions.add(id) else sessions.remove(id)
        sync()
    }

    fun setForeground(value: Boolean) {
        foreground = value
        sync()
    }

    fun dispose() {
        sessions.clear()
        foreground = false
        sync()
    }

    private fun sync() {
        val active = foreground && sessions.isNotEmpty() && accessGranted
        StreamingDndConditionProvider.active = active
        // Always retry release on resume, including after access has been restored.
        updateRule(active)
    }

    private fun updateRule(active: Boolean) {
        if (!accessGranted) return
        try {
            var ruleId = preferences.getString(RULE_ID, null)
            if (ruleId != null && manager.getAutomaticZenRule(ruleId) == null) {
                preferences.edit().remove(RULE_ID).apply()
                ruleId = null
            }
            // Adopt, rename and dedupe rules this provider owns. A lost stored
            // id — app-data clear, reinstall — leaves the old system rule
            // behind, so a fresh create would add a second mode instead of
            // reusing the first. The original FlixQuest app (same package and
            // provider) can also have left one behind.
            ruleId = adoptOwnedRule(ruleId)
            if (ruleId == null && active) {
                val policyBuilder = ZenPolicy.Builder()
                    .disallowAllSounds()
                    .allowMedia(true)
                    .allowAlarms(true)
                    .hideAllVisualEffects()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    policyBuilder.allowConversations(ZenPolicy.CONVERSATION_SENDERS_NONE)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
                    policyBuilder.allowPriorityChannels(false)
                }
                ruleId = manager.addAutomaticZenRule(
                    AutomaticZenRule(
                        RULE_NAME,
                        ComponentName(context, StreamingDndConditionProvider::class.java),
                        null,
                        conditionId(context),
                        policyBuilder.build(),
                        NotificationManager.INTERRUPTION_FILTER_PRIORITY,
                        true,
                    ),
                )
                if (ruleId != null) preferences.edit().putString(RULE_ID, ruleId).commit()
            }
            if (ruleId != null) {
                manager.setAutomaticZenRuleState(ruleId, condition(context, active))
            }
        } catch (error: RuntimeException) {
            // Access can be revoked while a player is open. Never break playback.
            Log.w("StreamingDnd", "Unable to update streaming rule", error)
        }
    }

    /**
     * Reuse the one rule this provider owns: rename it to [RULE_NAME] when it
     * still carries the old "FlixQuest streaming" name, and delete any extra
     * owned rules so Settings > Modes never lists the mode twice. Returns the
     * adopted rule id, or null when no owned rule exists.
     */
    private fun adoptOwnedRule(storedId: String?): String? {
        val owner = ComponentName(context, StreamingDndConditionProvider::class.java)
        val owned = manager.automaticZenRules.filter { it.value.owner == owner }
        if (owned.isEmpty()) {
            return storedId?.takeIf { manager.getAutomaticZenRule(it) != null }
        }
        // Prefer the stored rule; otherwise keep the first owned one.
        val keptId = storedId?.takeIf { owned.containsKey(it) } ?: owned.keys.first()
        val kept = owned.getValue(keptId)
        if (kept.name != RULE_NAME) {
            manager.updateAutomaticZenRule(
                keptId,
                AutomaticZenRule(
                    RULE_NAME,
                    kept.owner,
                    // No legacy condition Uri: the creation path passes null
                    // here too; conditionId is what the rule is keyed on.
                    null,
                    kept.conditionId,
                    kept.zenPolicy,
                    kept.interruptionFilter,
                    kept.isEnabled,
                ),
            )
        }
        for ((id, _) in owned) {
            if (id != keptId) manager.removeAutomaticZenRule(id)
        }
        preferences.edit().putString(RULE_ID, keptId).commit()
        return keptId
    }

    companion object {
        private const val RULE_ID = "rule_id"

        /** The name shown for the mode in Settings > Modes. */
        const val RULE_NAME = "FliXtended streaming"

        fun conditionId(context: Context): Uri =
            Uri.parse("condition://${context.packageName}/streaming")

        fun condition(context: Context, active: Boolean) = Condition(
            conditionId(context),
            RULE_NAME,
            if (active) Condition.STATE_TRUE else Condition.STATE_FALSE,
        )
    }
}
