/**
 * @file AppServices.ets
 * @description 应用服务统一初始化入口。EntryAbility（主进程）与
 * EntryFormAbility（卡片扩展进程）均通过本入口完成各业务单例的加载
 * 与装配，保证两个进程看到一致的持久化数据与行情能力。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { common } from '@kit.AbilityKit';
import { QuoteService } from './QuoteService';
import { GroupService } from './GroupService';
import { AlertEngine } from './AlertEngine';
import { WidgetService } from './WidgetService';
import { StockDirectoryService } from './StockDirectoryService';

/**
 * 应用服务统一初始化入口（EntryAbility / EntryFormAbility 均调用，幂等）。
 *
 * 职责：
 * 1. 依次触发各持久化服务的数据加载（分组、提醒规则、卡片登记、全A目录）；
 * 2. 将提醒引擎挂接为行情服务的监听器，打通"行情 -> 规则评估"链路；
 * 3. 启动行情轮询（tick 定时器 + 服务器轮询）。
 *
 * 采用静态标志位保证重复调用（主进程 + 卡片进程、多次 onAddForm）无副作用。
 */
export class AppServices {
  private static initialized: boolean = false;

  /**
   * 初始化全部应用服务（幂等，仅首次调用生效）。
   *
   * @param context 应用上下文（UIAbilityContext 或 FormExtensionAbility 的 Context），
   *                用于 preferences 与文件目录的初始化
   * @example
   * ```ts
   * AppServices.init(this.context); // EntryAbility.onCreate / EntryFormAbility.onAddForm
   * ```
   */
  static init(context: common.Context): void {
    if (AppServices.initialized) {
      return;
    }
    AppServices.initialized = true;
    GroupService.getInstance().ensureLoaded(context);
    AlertEngine.getInstance().ensureLoaded(context);
    WidgetService.getInstance().ensureLoaded(context);
    StockDirectoryService.getInstance().ensureLoaded(context);
    const quoteService = QuoteService.getInstance();
    // 提醒引擎订阅行情快照，实现"行情更新 -> 规则评估 -> 触发通知"的自动链路
    quoteService.addListener(AlertEngine.getInstance().onQuotes);
    quoteService.start();
  }
}
