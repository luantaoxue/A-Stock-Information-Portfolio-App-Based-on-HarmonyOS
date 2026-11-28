/**
 * @file NotificationService.ets
 * @description 系统通知服务（静态工具类）。负责提醒通知的发布、
 * 通知授权申请、提醒提示音（880Hz 双响 PCM 铃声，RINGTONE 通道
 * 失败回退 MUSIC 通道）与 300ms 震动。通知点击后通过 wantAgent
 * 携带 stockCode 参数拉起应用跳转到对应 K线页。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { notificationManager } from '@kit.NotificationKit';
import { wantAgent, common } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { vibrator } from '@kit.SensorServiceKit';
import { StockQuote } from '../model/StockQuote';
import { FormatUtil } from '../utils/FormatUtil';

/**
 * 通知服务：发布带跳转参数的提醒通知 + 提示音（双响铃声）+ 震动。
 * 全部方法为静态方法，无实例状态（仅记录授权是否已申请过）。
 * 音频与震动能力不可用（如模拟器 blocklist）时静默降级，
 * 保证提醒链路不因此崩溃。
 */
export class NotificationService {
  private static requested: boolean = false; // 授权申请只执行一次的标志

  /**
   * 申请通知授权（系统只会弹一次授权弹窗）。
   * 静态标志保证应用生命周期内仅请求一次；用户拒绝后由系统设置管理。
   *
   * @param context UIAbility 上下文（授权弹窗宿主）
   */
  static requestPermission(context: common.UIAbilityContext): void {
    if (NotificationService.requested) {
      return;
    }
    NotificationService.requested = true;
    notificationManager.requestEnableNotification(context).catch(() => {
      // 用户拒绝或系统限制时静默，不打断启动流程
    });
  }

  /**
   * 发送提醒：每只命中股票各发一条通知；铃声与震动各执行一次。
   * 无命中行情时直接返回（不产生任何通知与提示音）。
   *
   * @param ruleName 规则名称（作为通知正文）
   * @param quotes   命中规则的行情列表
   */
  static sendAlert(ruleName: string, quotes: StockQuote[]): void {
    if (quotes.length === 0) {
      return;
    }
    for (let i = 0; i < quotes.length; i++) {
      NotificationService.publishAlert(ruleName, quotes[i]);
    }
    try {
      NotificationService.playAlertRingtone();
      NotificationService.vibrateOnce();
    } catch (err) {
      // 音频/震动模块不可用（如模拟器 blocklist）时静默跳过，保证提醒链路不崩溃
    }
  }

  /**
   * 试听提示音（提醒中心"测试提醒音"按钮）。
   * 与真实提醒使用完全一致的铃声与震动效果。
   */
  static testRingtone(): void {
    try {
      NotificationService.playAlertRingtone();
      NotificationService.vibrateOnce();
    } catch (err) {
      // 音频/震动模块不可用时静默跳过
    }
  }

  /**
   * 发布单条通知（点击携带 stockCode 跳转应用）。
   * 通知经 wantAgent 绑定跳转意图：点击后以 START_ABILITY 方式拉起
   * EntryAbility，并透传 stockCode 参数（由 EntryAbility 解析后写入
   * AppStorage 驱动 K线页跳转）。通知 id 取当前时间戳（%1000000），
   * 保证多条通知互不覆盖。
   *
   * @param ruleName 规则名称（通知正文）
   * @param q        命中的单只行情（补充文本：名称 + 现价 + 带符号涨跌幅）
   */
  private static publishAlert(ruleName: string, q: StockQuote): void {
    const wantAgentInfo: wantAgent.WantAgentInfo = {
      wants: [
        {
          bundleName: 'com.example.myapplication', // 应用包名
          abilityName: 'EntryAbility',              // 拉起的目标 Ability
          parameters: { 'stockCode': q.stockCode }  // 点击通知透传的股票代码
        }
      ],
      operationType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG] // 复用已存在实例
    };
    wantAgent.getWantAgent(wantAgentInfo).then((agent) => {
      const request: notificationManager.NotificationRequest = {
        id: Date.now() % 1000000, // 时间戳低位作通知 id，避免相互覆盖
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: '鸿股通·价格提醒',
            text: ruleName,
            additionalText: q.stockName + ' ' + q.currentPrice.toFixed(2) + ' ' + FormatUtil.signedPercent(q.changePercent)
          }
        },
        wantAgent: agent
      };
      notificationManager.publish(request).catch(() => {
        // 通知发布失败（未授权等）静默
      });
    }).catch(() => {
    });
  }

  /**
   * 双响提示音（880Hz，两段各约 180ms，总时长约 550ms）。
   * 先以 RINGTONE 通道播放，失败时回退 MUSIC 通道；设备不支持音频
   * 能力（canIUse 探测）时直接跳过。
   */
  private static playAlertRingtone(): void {
    if (!canIUse('SystemCapability.Multimedia.Audio.Core')) {
      return; // 设备不支持音频能力（模拟器），跳过提示音
    }
    try {
      const pcm = NotificationService.buildBeepPcm();
      // RINGTONE 通道失败（被 blocklist 或通道不可用）时回退 MUSIC 通道
      NotificationService.renderBeep(pcm, audio.StreamUsage.STREAM_USAGE_RINGTONE).catch(() => {
        return NotificationService.renderBeep(pcm, audio.StreamUsage.STREAM_USAGE_MUSIC);
      }).catch(() => {
      });
    } catch (err) {
      // audio 模块被 blocklist 时命名空间为 undefined，读取 StreamUsage 会同步抛错，此处兜底
    }
  }

  /**
   * 震动一次（时长 300ms，用途 notification）。
   */
  private static vibrateOnce(): void {
    const effect: vibrator.VibrateTime = { type: 'time', duration: 300 };
    const attr: vibrator.VibrateAttribute = { usage: 'notification' };
    vibrator.startVibration(effect, attr).catch(() => {
      // 震动失败（设备不支持/未授权 VIBRATE）静默
    });
  }

  /**
   * 生成 16bit PCM 提示音数据。
   * 参数：44100Hz 采样率、单声道、总时长 550ms；两段 beep 各 180ms
   * （起点 0ms 与 260ms），880Hz 正弦波，段首尾各 10ms 线性淡入淡出，
   * 峰值幅度 0.6。
   *
   * @returns 16bit 小端 PCM 采样数据
   */
  private static buildBeepPcm(): Int16Array {
    const sampleRate = 44100;                                  // 采样率
    const total = Math.floor(sampleRate * 0.55);               // 总采样点数（550ms）
    const pcm = new Int16Array(total);
    const fade = Math.floor(sampleRate * 0.01);                // 淡入淡出长度（10ms）
    const seg1Start = 0;                                       // 第一段起点（0ms）
    const seg2Start = Math.floor(sampleRate * 0.26);           // 第二段起点（260ms）
    const segLen = Math.floor(sampleRate * 0.18);              // 每段时长（180ms）
    for (let i = 0; i < total; i++) {
      let on = false;      // 当前采样点是否处于 beep 段内
      let segStart = 0;    // 当前所属段的起点（用于计算段内相对时间）
      if (i >= seg1Start && i < seg1Start + segLen) {
        on = true;
        segStart = seg1Start;
      } else if (i >= seg2Start && i < seg2Start + segLen) {
        on = true;
        segStart = seg2Start;
      }
      if (!on) {
        pcm[i] = 0; // 段外静音
        continue;
      }
      // 段内：计算淡入淡出增益包络
      const t = i - segStart;
      let gain = 1;
      if (t < fade) {
        gain = t / fade;                    // 淡入
      } else if (t > segLen - fade) {
        gain = (segLen - t) / fade;         // 淡出
      }
      // 880Hz 正弦波 × 增益 × 0.6 峰值幅度，量化到 16bit
      const v = Math.sin(2 * Math.PI * 880 * (i / sampleRate)) * gain * 0.6;
      pcm[i] = Math.round(v * 32767);
    }
    return pcm;
  }

  /**
   * 用 AudioRenderer 播放 PCM；usage 指定输出通道
   * （RINGTONE 失败时由调用方回退 MUSIC 通道重试）。
   * 播放完成后释放渲染器资源。
   *
   * @param pcm   16bit PCM 采样数据
   * @param usage 音频通道用途（RINGTONE / MUSIC）
   * @returns 播放完成的 Promise
   */
  private static async renderBeep(pcm: Int16Array, usage: audio.StreamUsage): Promise<void> {
    // 流信息：44100Hz 单声道 16bit 小端裸 PCM
    const streamInfo: audio.AudioStreamInfo = {
      samplingRate: 44100,
      channels: audio.AudioChannel.CHANNEL_1,
      sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
      encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
    };
    const rendererInfo: audio.AudioRendererInfo = {
      usage: usage,
      rendererFlags: 0
    };
    const opts: audio.AudioRendererOptions = {
      streamInfo: streamInfo,
      rendererInfo: rendererInfo
    };
    const renderer = await audio.createAudioRenderer(opts);
    try {
      await renderer.start();
      await renderer.write(pcm.buffer);
      await NotificationService.delay(600); // 等待播放结束（数据总长 550ms，留 50ms 余量）
      await renderer.stop();
    } finally {
      await renderer.release(); // 无论成功失败都释放渲染器
    }
  }

  /**
   * 延时工具（Promise 版 setTimeout）。
   *
   * @param ms 延迟毫秒数
   * @returns 到期 resolve 的 Promise
   */
  private static delay(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }
}
