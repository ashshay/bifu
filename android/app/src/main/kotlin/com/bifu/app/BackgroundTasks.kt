package com.bifu.app

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/// 通知中心的后台周期检查：`JobScheduler` 周期任务 + 无头 Flutter 引擎。
///
/// 计划参数存在独立的原生 SharedPreferences（`bifu_bg_schedule`），设备重启或系统
/// 时间变化时无需启动主引擎也能直接恢复；真正拉取与发通知仍交给 Dart 侧
/// （`lib/background.dart` 的 `bifuBackgroundMain`），这样通知的开关、去重与文案
/// 只有一份实现。
object BifuScheduleManager {
    private const val PREFS_NAME = "bifu_bg_schedule"
    private const val KEY_NOTICE_INTERVAL_MIN = "notice_interval_minutes"

    const val JOB_ID_NOTICES = 4102
    const val EXTRA_TASK = "task"
    const val TASK_CHECK_NOTICES = "check_notices"

    /// 同步周期检查间隔；`intervalMinutes <= 0` 时取消。
    ///
    /// Android 的周期任务下限是 15 分钟，更短的间隔抬到 15。
    fun syncNoticeCheck(context: Context, intervalMinutes: Int): Boolean {
        val minutes = intervalMinutes.coerceAtLeast(0)
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putInt(KEY_NOTICE_INTERVAL_MIN, minutes)
            .apply()
        return scheduleNoticeJob(context, minutes)
    }

    /// 设备重启、应用覆盖升级、时间/时区变化后恢复计划。
    fun restoreAll(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val interval = prefs.getInt(KEY_NOTICE_INTERVAL_MIN, 0)
        scheduleNoticeJob(context, interval)
    }

    private fun scheduleNoticeJob(context: Context, intervalMinutes: Int): Boolean {
        val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
            ?: return false
        if (intervalMinutes <= 0) {
            scheduler.cancel(JOB_ID_NOTICES)
            return true
        }
        val periodMs = maxOf(intervalMinutes, 15) * 60_000L
        val extras = PersistableBundle().apply {
            putString(EXTRA_TASK, TASK_CHECK_NOTICES)
        }
        val info = JobInfo.Builder(
            JOB_ID_NOTICES,
            ComponentName(context, BifuBackgroundJobService::class.java),
        )
            .setExtras(extras)
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setPeriodic(periodMs)
            .setPersisted(true)
            .build()
        return scheduler.schedule(info) == JobScheduler.RESULT_SUCCESS
    }
}

/// 设备重启、应用覆盖升级、时间/时区变化后自动恢复通知检查计划。
class BifuBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (
            action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED ||
            action == Intent.ACTION_TIME_CHANGED ||
            action == Intent.ACTION_TIMEZONE_CHANGED
        ) {
            BifuScheduleManager.restoreAll(context)
        }
    }
}

/// 无头 Flutter 后台执行服务：跑一次 `check_notices`，完成后立即销毁引擎释放内存。
class BifuBackgroundJobService : JobService() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val pendingQueue = ArrayDeque<JobParameters>()
    private var activeJob: JobParameters? = null
    private var activeEngine: FlutterEngine? = null
    private var timeoutRunnable: Runnable? = null

    override fun onStartJob(params: JobParameters): Boolean {
        mainHandler.post {
            pendingQueue.addLast(params)
            if (activeJob == null) {
                startNext()
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        mainHandler.post {
            pendingQueue.removeAll { it.jobId == params.jobId }
            if (activeJob?.jobId == params.jobId) {
                cleanupActiveEngine()
                activeJob = null
                startNext()
            }
        }
        return false
    }

    override fun onDestroy() {
        cleanupActiveEngine()
        pendingQueue.clear()
        activeJob = null
        super.onDestroy()
    }

    private fun startNext() {
        if (activeJob != null || pendingQueue.isEmpty()) return
        val job = pendingQueue.removeFirst()
        val task = job.extras.getString(BifuScheduleManager.EXTRA_TASK)
        if (task.isNullOrBlank()) {
            jobFinished(job, false)
            startNext()
            return
        }
        activeJob = job
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)

            val engine = FlutterEngine(applicationContext)
            activeEngine = engine

            MethodChannel(engine.dartExecutor.binaryMessenger, "bifu/background")
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "takeTask" -> result.success(task)
                        "finish" -> {
                            result.success(null)
                            completeActiveJob(job)
                        }
                        else -> result.notImplemented()
                    }
                }

            // 一轮通知检查最多 45 秒：知乎接口慢或断网时不要占着引擎不放。
            val guard = Runnable { completeActiveJob(job) }
            timeoutRunnable = guard
            mainHandler.postDelayed(guard, 45_000L)

            val entrypoint = DartExecutor.DartEntrypoint(
                loader.findAppBundlePath(),
                "package:bifu/background.dart",
                "bifuBackgroundMain",
            )
            engine.dartExecutor.executeDartEntrypoint(entrypoint)
        } catch (_: Throwable) {
            completeActiveJob(job)
        }
    }

    private fun completeActiveJob(job: JobParameters) {
        if (activeJob?.jobId != job.jobId) return
        cleanupActiveEngine()
        activeJob = null
        jobFinished(job, false)
        startNext()
    }

    private fun cleanupActiveEngine() {
        timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        timeoutRunnable = null
        try {
            activeEngine?.destroy()
        } catch (_: Throwable) {
        }
        activeEngine = null
    }
}
