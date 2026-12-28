package dev.daifukusensei.kenjis_card_collection

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.app.Activity
import android.os.Build
import android.os.CancellationSignal
import android.view.WindowInsets
import android.view.WindowInsetsAnimationControlListener
import android.view.WindowInsetsAnimationController
import android.view.WindowInsetsController
import android.view.animation.LinearInterpolator
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * "fade" {show, ms}: Android's status and navigation bars fade where they
 * are, in step with the app's own bars; 0 ms: at once. Android's own
 * animation turns the buttons pale in two frames and slides them away
 * (0.35.0). Answers false before Android 11, which can't.
 */
class SystemBarsChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private var fading: CancellationSignal? = null

    init {
        MethodChannel(messenger, "SystemBarsChannel").setMethodCallHandler { call, result ->
            if (call.method != "fade") {
                result.notImplemented()
            } else if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
                result.success(false)
            } else {
                fade(call.argument<Boolean>("show")!!, call.argument<Int>("ms")!!.toLong())
                result.success(true)
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun fade(show: Boolean, ms: Long) {
        val bars = activity.window.insetsController ?: return
        val types = WindowInsets.Type.systemBars()
        // Hidden, a swipe from the edge shows them for a moment.
        bars.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        val signal = CancellationSignal()
        val before = fading
        fading = signal
        before?.cancel()
        val listener = object : WindowInsetsAnimationControlListener {
            override fun onReady(controller: WindowInsetsAnimationController, ready: Int) {
                val from = if (show) 0f else 1f
                ValueAnimator.ofFloat(from, 1 - from).apply {
                    duration = ms
                    interpolator = LinearInterpolator()
                    addUpdateListener {
                        if (controller.isReady) {
                            controller.setInsetsAndAlpha(
                                controller.shownStateInsets, it.animatedValue as Float, it.animatedFraction,
                            )
                        } else {
                            cancel()
                        }
                    }
                    addListener(object : AnimatorListenerAdapter() {
                        override fun onAnimationEnd(animation: Animator) {
                            if (controller.isReady) controller.finish(show)
                        }
                    })
                    start()
                }
            }

            override fun onFinished(controller: WindowInsetsAnimationController) = Unit

            override fun onCancelled(controller: WindowInsetsAnimationController?) {
                // Whatever went wrong, they end up as asked; a newer fade
                // sees to that itself.
                if (fading === signal) if (show) bars.show(types) else bars.hide(types)
            }
        }
        // Controlled while all are shown, they count as hidden from the start,
        // and Android turns dark buttons white at once: they went pale in two
        // frames. With one of the types hidden already (no phone has a
        // caption bar) they count as shown until finish().
        if (!show) bars.hide(WindowInsets.Type.captionBar())
        bars.controlWindowInsetsAnimation(types, ms, LinearInterpolator(), signal, listener)
    }
}
