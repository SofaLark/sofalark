package com.sofalark.app.cast

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.PowerManager
import com.sofalark.app.MainActivity
import com.sofalark.app.R

/** Keeps the phone awake while a TV plays: the film may go through it, and the next episode comes from it. Says so in a notification. */
class CastService : Service() {
    private var cpu: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    override fun onBind(i: Intent?) = null
    override fun onStartCommand(i: Intent?, flags: Int, id: Int): Int {
        when (i?.action) { STOP -> { Cast.stop(); stopSelf(); return START_NOT_STICKY }; PAUSE -> { Cast.toggle(); return START_NOT_STICKY } }
        getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel("cast", "Playing on a TV", NotificationManager.IMPORTANCE_LOW))
        if (Build.VERSION.SDK_INT >= 29) startForeground(7, note(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK) else startForeground(7, note())
        if (cpu == null) {
            cpu = getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "sofalark:cast").apply { setReferenceCounted(false); acquire(8 * 3600_000L) }
            @Suppress("DEPRECATION")
            wifi = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager).createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "sofalark:cast").apply { setReferenceCounted(false); acquire() }
        }
        return START_NOT_STICKY
    }
    private fun note(): Notification {
        fun act(what: String, n: Int) = PendingIntent.getService(this, n, Intent(this, CastService::class.java).setAction(what), PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, "cast").setSmallIcon(R.drawable.icon_one).setColor(0xFF0F5F50.toInt())
            .setContentTitle(Cast.item?.title ?: "Sofalark").setContentText("Playing on ${Cast.tv?.name ?: "your TV"}").setOngoing(true).setOnlyAlertOnce(true)
            .setContentIntent(PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE))
            .addAction(Notification.Action.Builder(null, "Pause or play", act(PAUSE, 1)).build()).addAction(Notification.Action.Builder(null, "Stop on the TV", act(STOP, 2)).build()).build()
    }
    override fun onDestroy() { cpu?.let { if (it.isHeld) it.release() }; wifi?.let { if (it.isHeld) it.release() }; super.onDestroy() }

    companion object {
        private const val STOP = "stop"; private const val PAUSE = "pause"
        fun start(c: Context) { try { c.startForegroundService(Intent(c, CastService::class.java)) } catch (e: IllegalStateException) { } } // not from the background: goes on while the app is open
        fun stop(c: Context) { c.stopService(Intent(c, CastService::class.java)) }
    }
}
