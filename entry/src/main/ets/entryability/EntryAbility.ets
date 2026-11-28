/**
 * @file EntryAbility.ets
 * @description 应用入口 UIAbility。负责：
 * 1. 解析冷启动 / 热启动 Want 中携带的股票代码（通知 wantAgent 直传
 *    或桌面卡片 postCardAction 序列化参数），写入 AppStorage
 *    'pendingStockCode' 供 Index 页消费并跳转 K 线页；
 * 2. 初始化 AppServices 应用级单例服务（行情、分组、预警、目录等）；
 * 3. 加载主页面 pages/Index 并在 UI 就绪后请求通知授权。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppServices } from '../service/AppServices';
import { NotificationService } from '../service/NotificationService';

/**
 * Want.parameters['params'] 字段的原始载荷模型（卡片 postCardAction
 * 以 JSON 字符串形式透传业务参数）。
 */
interface CodePayloadRaw {
  stockCode?: string;
}

/**
 * 入口 Ability：解析通知/卡片跳转参数，初始化应用服务。
 */
export default class EntryAbility extends UIAbility {
  /**
   * 冷启动：从 Want 提取股票代码存入 AppStorage，并初始化应用服务。
   *
   * @param want        启动 Want（可能携带通知/卡片参数）
   * @param launchParam 启动参数
   */
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    AppStorage.setOrCreate('pendingStockCode', EntryAbility.extractCode(want));
    AppServices.init(this.context);
  }

  /**
   * 热启动（应用已在后台/前台）：仅提取并更新待跳转股票代码，
   * 不重复初始化服务。
   *
   * @param want        最新 Want
   * @param launchParam 启动参数
   */
  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    const code = EntryAbility.extractCode(want);
    if (code.length > 0) {
      AppStorage.setOrCreate('pendingStockCode', code);
    }
  }

  /**
   * 窗口阶段创建：加载主页面 pages/Index；加载成功后请求
   * 通知授权（需在 UI 就绪后调用，系统仅首次弹窗）。
   *
   * @param windowStage 主窗口
   */
  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x0200, 'EntryAbility', 'loadContent failed: %{public}s', JSON.stringify(err));
        return;
      }
      // 通知授权需在应用UI加载完成后调用（系统仅首次弹窗）
      NotificationService.requestPermission(this.context);
    });
  }

  /**
   * 从 Want 参数提取股票代码。兼容两种来源：
   * 1. 通知 wantAgent 直接携带 parameters['stockCode']；
   * 2. 桌面卡片 postCardAction 将业务参数序列化为
   *    parameters['params']（JSON 字符串），需二次解析。
   * 解析失败一律返回空串（不触发跳转）。
   *
   * @param want 启动 Want
   * @returns 股票代码（如 '600036.SH'），无则空串
   */
  private static extractCode(want: Want): string {
    const params = want.parameters;
    if (params === undefined) {
      return '';
    }
    // 来源一：通知 wantAgent 直传
    const direct = params['stockCode'];
    if (typeof direct === 'string' && direct.length > 0) {
      return direct;
    }
    // 来源二：卡片 postCardAction 序列化 JSON
    const nested = params['params'];
    if (typeof nested === 'string' && nested.length > 0) {
      try {
        const parsed = JSON.parse(nested) as CodePayloadRaw;
        if (parsed !== null && typeof parsed === 'object' && typeof parsed.stockCode === 'string') {
          return parsed.stockCode;
        }
      } catch (err) {
        return '';
      }
    }
    return '';
  }
}
