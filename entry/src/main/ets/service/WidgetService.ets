/**
 * @file WidgetService.ets
 * @description 桌面卡片服务（单例）。负责桌面 widget 卡片的登记、
 * 注销、尺寸变更维护，卡片数据的构建（全字符串键值，供卡片页
 * LocalStorage 绑定）以及基于 formProvider.updateForm 的主动推送。
 * 行情来源由 quoteProvider 注入（主进程为 QuoteService 实时行情），
 * 未注入时回退 MockDataService 模拟数据；连续推送失败 3 次的卡片
 * 视为已被用户删除并自动注销。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { formBindingData, formProvider } from '@kit.FormKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MockDataService } from './MockDataService';
import { GroupService } from './GroupService';
import { StockQuote } from '../model/StockQuote';
import { StockUniverse } from '../model/StockUniverse';
import { DateUtil } from '../utils/DateUtil';
import { FormatUtil } from '../utils/FormatUtil';

/**
 * 已添加的桌面卡片登记项。
 */
class WidgetCard {
  formId: string = '';            // 卡片实例 ID（formProvider 推送目标）
  formName: string = '';          // 卡片名称（StockWidgetCard / WatchlistWidgetCard）
  stockCode: string = '';         // 绑定的股票代码（仅单只股票卡片使用）
  dimension: string = '2*2';      // 卡片尺寸（'2*2' / '2*4' / '4*4'）
  failCount: number = 0;          // 连续推送失败次数（用于自动清理失效卡片）
}

/** 持久化 JSON 中的单个卡片原始结构 */
interface CardRaw {
  formId?: string;
  formName?: string;
  stockCode?: string;
  dimension?: string;
}

/**
 * 桌面卡片服务：登记/注销卡片，构建卡片数据并主动推送刷新。
 *
 * 推送链路：QuoteService 每 3 个 tick 调用 pushAllCards() → 逐卡片
 * buildCardData() 组装字符串键值 → formProvider.updateForm 推送到桌面。
 *
 * 持久化：preferences('stock_store')，键 widgetCards；formId 在应用
 * 重启后依然有效，保证卡片登记关系跨启动恢复。
 */
export class WidgetService {
  private static instance: WidgetService | null = null;
  private static readonly DOMAIN: number = 0x0202;  // hilog 日志域
  private prefs: preferences.Preferences | null = null; // 持久化存储（未初始化时为 null）
  private cards: WidgetCard[] = [];                  // 已登记的卡片列表
  private quoteProvider: ((code: string) => StockQuote | null) | null = null; // 行情提供者（注入）

  /**
   * 获取单例。
   *
   * @returns WidgetService 全局唯一实例
   */
  static getInstance(): WidgetService {
    if (WidgetService.instance === null) {
      WidgetService.instance = new WidgetService();
    }
    return WidgetService.instance;
  }

  /**
   * 注册行情提供者（主进程由 QuoteService 注册，提供服务器实时行情；
   * 未注册时回退模拟数据）。
   * FormExtensionAbility 进程与主进程隔离、无法访问 QuoteService，
   * 因此卡片进程不注入该提供者，直接使用 MockDataService 模拟数据。
   *
   * @param provider 行情查询函数（按代码返回行情，无数据返回 null）
   */
  setQuoteProvider(provider: (code: string) => StockQuote | null): void {
    this.quoteProvider = provider;
  }

  /**
   * 单只行情查询：优先注入的服务器行情，未注入时回退模拟数据。
   *
   * @param code 股票代码
   * @returns 行情；无数据返回 null
   */
  private quoteOf(code: string): StockQuote | null {
    if (this.quoteProvider !== null) {
      return this.quoteProvider(code);
    }
    return MockDataService.getQuote(code);
  }

  /**
   * 初始化并加载持久化的卡片登记表（幂等）。
   * 从 preferences('stock_store') 读取 widgetCards 键并解析；
   * 解析或存储异常时静默降级为空列表。
   *
   * @param context 应用上下文（用于创建 preferences 实例）
   */
  ensureLoaded(context: common.Context): void {
    if (this.prefs !== null) {
      return;
    }
    try {
      const options: preferences.Options = { name: 'stock_store' };
      this.prefs = preferences.getPreferencesSync(context, options);
      const stored = this.prefs.getSync('widgetCards', '');
      if (typeof stored === 'string' && stored.length > 0) {
        this.cards = WidgetService.parseCards(stored);
      }
    } catch (err) {
      // 存储异常时降级：卡片登记表为空，等新卡片添加后重建
    }
  }

  /**
   * 登记卡片（同一 formId 重复登记时更新登记信息）。
   *
   * @param formId    卡片实例 ID（空串忽略，防御非法回调）
   * @param formName  卡片名称
   * @param stockCode 绑定的股票代码
   * @param dimension 卡片尺寸字符串
   */
  registerCard(formId: string, formName: string, stockCode: string, dimension: string): void {
    if (formId.length === 0) {
      return;
    }
    // 已登记：覆盖更新（onAddForm 可能对同一 formId 多次回调）
    for (let i = 0; i < this.cards.length; i++) {
      if (this.cards[i].formId === formId) {
        this.cards[i].formName = formName;
        this.cards[i].stockCode = stockCode;
        this.cards[i].dimension = dimension;
        this.saveCards();
        return;
      }
    }
    // 未登记：追加新卡片
    const card = new WidgetCard();
    card.formId = formId;
    card.formName = formName;
    card.stockCode = stockCode;
    card.dimension = dimension;
    this.cards.push(card);
    this.saveCards();
  }

  /**
   * 卡片尺寸变化（用户拖拽调整大小）。
   * 尺寸未变化时不触发落盘。
   *
   * @param formId    卡片实例 ID
   * @param dimension 新尺寸字符串
   */
  updateCardDimension(formId: string, dimension: string): void {
    for (let i = 0; i < this.cards.length; i++) {
      if (this.cards[i].formId === formId) {
        if (this.cards[i].dimension !== dimension) {
          this.cards[i].dimension = dimension;
          this.saveCards();
        }
        return;
      }
    }
  }

  /**
   * 卡片被移除（用户从桌面删除卡片）。
   *
   * @param formId 卡片实例 ID
   */
  unregisterCard(formId: string): void {
    for (let i = 0; i < this.cards.length; i++) {
      if (this.cards[i].formId === formId) {
        this.cards.splice(i, 1);
        this.saveCards();
        return;
      }
    }
  }

  /**
   * 构建卡片数据（全部字符串，供卡片页 LocalStorage 绑定）。
   * 按 formName 分流：
   * - WatchlistWidgetCard：四大指数（idx1~idx4）+ 自选前六（s1~s6），
   *   自选为空时回退默认三只，另附更新时间；
   * - StockWidgetCard（单只股票）：股票名/代码/现价/涨跌幅/涨跌额，
   *   代码为空时回退 '600036.SH'。
   * 键名与卡片页 LocalStorage.getShared().get(...) 的取值键一一对应。
   *
   * @param formName  卡片名称
   * @param stockCode 绑定的股票代码（仅单只卡片使用）
   * @param dimension 卡片尺寸字符串
   * @returns 卡片数据（字符串键值对）
   */
  buildCardData(formName: string, stockCode: string, dimension: string): Record<string, string> {
    const data: Record<string, string> = {};
    data['dimension'] = dimension;
    if (formName === 'WatchlistWidgetCard') {
      // 四大指数（不足 4 个时按实际数量输出）
      const idxCount = StockUniverse.INDEXES.length < 4 ? StockUniverse.INDEXES.length : 4;
      for (let i = 0; i < idxCount; i++) {
        const def = StockUniverse.INDEXES[i];
        const q = this.quoteOf(def.code);
        data['idxName' + (i + 1)] = q !== null ? q.stockName : def.name;
        data['idxPrice' + (i + 1)] = q !== null ? q.currentPrice.toFixed(2) : '--';
        data['idxChange' + (i + 1)] = q !== null ? FormatUtil.signedPercent(q.changePercent) : '--';
      }
      // 自选前六（全部分组去重合并后取前 6 只）
      let codes = GroupService.getInstance().watchedCodes();
      if (codes.length === 0) {
        // 无自选时回退默认代码，保证卡片有内容展示
        codes = ['600036.SH', '600519.SH', '601318.SH'];
      }
      for (let i = 0; i < 6; i++) {
        const code = codes.length > i ? codes[i] : '';
        const q = code.length > 0 ? this.quoteOf(code) : null;
        data['sName' + (i + 1)] = q !== null ? q.stockName : '暂无自选';
        data['sPrice' + (i + 1)] = q !== null ? q.currentPrice.toFixed(2) : '--';
        data['sChange' + (i + 1)] = q !== null ? FormatUtil.signedPercent(q.changePercent) : '--';
      }
      data['updateTime'] = DateUtil.formatClock(Date.now());
    } else {
      // 单只股票卡片：代码为空时回退默认标的
      const code = stockCode.length > 0 ? stockCode : '600036.SH';
      const q = this.quoteOf(code);
      data['wName'] = q !== null ? q.stockName : '招商银行';
      data['wCode'] = q !== null ? q.stockCode : code;
      data['wPrice'] = q !== null ? q.currentPrice.toFixed(2) : '--';
      data['wChange'] = q !== null ? FormatUtil.signedPercent(q.changePercent) : '--';
      data['wChangeAmount'] = q !== null ? FormatUtil.signed(q.calcChangeAmount(), 2) : '--';
      data['updateTime'] = DateUtil.formatClock(Date.now());
    }
    return data;
  }

  /**
   * 主动推送全部卡片（行情每 3 个 tick 调用一次）。
   * 逆序遍历以便安全删除失效卡片；推送成功则清零失败计数，失败则累加，
   * 连续失败 3 次视为卡片已被用户删除，自动注销并落盘。
   *
   * @returns 全部卡片推送完成的 Promise
   */
  async pushAllCards(): Promise<void> {
    // 逆序遍历：splice 删除当前元素不影响后续待遍历下标
    for (let i = this.cards.length - 1; i >= 0; i--) {
      const card = this.cards[i];
      const data = this.buildCardData(card.formName, card.stockCode, card.dimension);
      try {
        await formProvider.updateForm(card.formId, formBindingData.createFormBindingData(data));
        card.failCount = 0;
      } catch (err) {
        const e = err as BusinessError;
        card.failCount++;
        hilog.warn(WidgetService.DOMAIN, 'WidgetService',
          'updateForm %{public}s failed: %{public}s', card.formId, e.message);
        // 连续失败达阈值：卡片大概率已从桌面删除，自动注销
        if (card.failCount >= 3) {
          this.cards.splice(i, 1);
          this.saveCards();
          hilog.info(WidgetService.DOMAIN, 'WidgetService',
            'unregistered dead card %{public}s', card.formId);
        }
      }
    }
  }

  /**
   * 推送单个卡片（尺寸变化等场景）。
   * 仅更新目标卡片；失败只记录日志，不影响失败计数（非行情链路）。
   *
   * @param formId 卡片实例 ID
   * @returns 推送完成的 Promise
   */
  async pushCard(formId: string): Promise<void> {
    for (let i = 0; i < this.cards.length; i++) {
      const card = this.cards[i];
      if (card.formId !== formId) {
        continue;
      }
      const data = this.buildCardData(card.formName, card.stockCode, card.dimension);
      try {
        await formProvider.updateForm(card.formId, formBindingData.createFormBindingData(data));
      } catch (err) {
        const e = err as BusinessError;
        hilog.warn(WidgetService.DOMAIN, 'WidgetService',
          'updateForm %{public}s failed: %{public}s', card.formId, e.message);
      }
      return;
    }
  }

  /**
   * 卡片列表序列化并落盘（put + flush，失败静默）。
   */
  private saveCards(): void {
    const prefs = this.prefs;
    if (prefs === null) {
      return;
    }
    prefs.put('widgetCards', JSON.stringify(this.cards)).then(() => {
      return prefs.flush();
    }).catch(() => {
    });
  }

  /**
   * 解析持久化的卡片 JSON。
   * 逐字段校验类型并回退默认值；dimension 缺失时按卡片名称回退
   * 默认尺寸（Watchlist 为 2*4，其余 2*2）；formId 为空的记录丢弃。
   *
   * @param text JSON 文本
   * @returns 解析出的卡片列表（非法文本返回空数组）
   */
  private static parseCards(text: string): WidgetCard[] {
    try {
      const raw = JSON.parse(text) as CardRaw[];
      if (!Array.isArray(raw)) {
        return [];
      }
      const result: WidgetCard[] = [];
      for (let i = 0; i < raw.length; i++) {
        const r = raw[i];
        if (r === null || typeof r !== 'object') {
          continue;
        }
        const card = new WidgetCard();
        card.formId = typeof r.formId === 'string' ? r.formId : '';
        card.formName = typeof r.formName === 'string' ? r.formName : '';
        card.stockCode = typeof r.stockCode === 'string' ? r.stockCode : '';
        // 尺寸缺失回退：自选卡片默认 2*4，单只卡片默认 2*2
        card.dimension = typeof r.dimension === 'string' && r.dimension.length > 0
          ? r.dimension
          : (card.formName === 'WatchlistWidgetCard' ? '2*4' : '2*2');
        // formId 是推送的唯一凭据，为空的记录直接丢弃
        if (card.formId.length > 0) {
          result.push(card);
        }
      }
      return result;
    } catch (err) {
      return [];
    }
  }
}
