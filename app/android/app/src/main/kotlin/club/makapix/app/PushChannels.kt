package club.makapix.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build

/**
 * The notification channels of the Club's OS push (messages/0018-live-updates-push/ §2.3).
 *
 * The server names a channel in every message (`android.notification.channel_id`), and the ids
 * are its five push categories, so they must exist before a message arrives: they are created
 * every time the app starts. Creating a channel that exists only refreshes its name, which is
 * how a change of the app's language reaches the system settings; the member's own choices
 * for a channel (sound, importance, off) are never overwritten by this.
 *
 * Reactions and follows can come in numbers, so that one channel is silent by default; the
 * others make the default sound.
 */
object PushChannels {
    private val channels = listOf(
        Triple("conversation", R.string.push_channel_conversation, NotificationManager.IMPORTANCE_DEFAULT),
        Triple("appreciation", R.string.push_channel_appreciation, NotificationManager.IMPORTANCE_LOW),
        Triple("following", R.string.push_channel_following, NotificationManager.IMPORTANCE_DEFAULT),
        Triple("account", R.string.push_channel_account, NotificationManager.IMPORTANCE_DEFAULT),
        Triple("moderation", R.string.push_channel_moderation, NotificationManager.IMPORTANCE_DEFAULT),
    )

    fun ensure(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        for ((id, name, importance) in channels) {
            manager.createNotificationChannel(
                NotificationChannel(id, context.getString(name), importance)
            )
        }
    }

    /** Removes the app's notifications from the shade (and with them the launcher's dot). */
    fun clearShade(context: Context) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        manager?.cancelAll()
    }
}
