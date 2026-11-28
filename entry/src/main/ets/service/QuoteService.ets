/**
 * @file QuoteService.ets
 * @description 行情中枢服务（单例）。统一对外提供实时行情：
 * 内部维护 2 秒 tick（模拟兜底 + 桌面卡片推送节拍）与 3 秒服务器轮询
 * （本地行情服务器 /quotes 接口）两条节拍；按需动态计算轮询集合
 * （四大指数 + K线页焦点 + 自选股 + 启用规则代码 + 搜索预览），
 * 服务器连续失败时自动回退确定性模拟数据，恢复后自动切回。
 * 所有页面的行情展示、提醒引擎的规则评估、桌面卡片的数据推送
 * 均以本服务为唯一数据源。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { hilog } from '@kit.PerformanceAnalysisKit';
import { StockQuote } from '../model/StockQuote';
import { StockUniverse } from '../model/StockUniverse';
import { MockDataService } from './MockDataService';
import { MarketApiService } from './MarketApiService';
import { WidgetService } from './WidgetService';
import { GroupService } from './GroupService';
import { AlertEngine } from './AlertEngine';

/**
 * 行情服务：统一对外提供实时行情；按需轮询本地服务器（腾讯财经数据），
 * 轮询集合 = 四大指数 + K线页焦点 + 自选股 + 启用的提醒规则代码 + 搜索预览；
 * 服务器连续失败时自动回退确定性模拟数据。
 *
 * 数据流：
 * ```
 * MarketApiService.fetchQuotes（3s 轮询，分块请求）
 *   -> applyServerQuotes 写入 quoteMap（服务器数据优先）
 *   -> notify() 快照分发 -> 页面监听器 / AlertEngine.onQuotes
 * MockDataService.getAllQuotes（2s tick，仅服务器不可用时）
 *   -> quoteMap 合并（时间戳更新的胜出）
 *   -> 每 3 tick 触发 WidgetService.pushAllCards 推送桌面卡片
 * ```
 */
export class QuoteService {
  private static instance: QuoteService | null = null;
  private static readonly TICK_MS: number = 2000;          // tick 周期：模拟数据刷新与卡片推送节拍
  private static readonly POLL_MS: number = 3000;          // 与服务器缓存TTL对齐
  private static readonly SERVER_FAIL_LIMIT: number = 3;   // 连续失败回退阈值
  private static readonly MAX_POLL_CODES: number = 300;    // 轮询代码上限
  private static readonly CHUNK_SIZE: number = 80;         // 单次 /quotes 请求代码数
  private static readonly PREVIEW_CAP: number = 50;        // 搜索预览代码上限
  private static readonly DOMAIN: number = 0x0203;         // hilog 日志域
  private static readonly TAG: string = 'QuoteService';    // hilog 标签
  private quoteMap: Map<string, StockQuote> = new Map();   // 行情缓存：代码 -> 最新行情
  private listeners: ((quotes: StockQuote[]) => void)[] = []; // 行情快照监听器列表
  private timer: number = -1;                              // tick 定时器句柄
  private pollTimer: number = -1;                          // 服务器轮询定时器句柄
  private tickCount: number = 0;                           // tick 计数（每 3 次推送桌面卡片）
  private started: boolean = false;                        // start() 幂等标志
  private polling: boolean = false;                        // 轮询重入保护（上次未返回则跳过本次）
  private serverAlive: boolean = false;                    // 服务器行情是否可用
  private serverFailCount: number = 0;                     // 服务器连续失败计数
  private focusCode: string = '';          // K线页当前查看的代码
  private previewCodes: string[] = [];     // 搜索页预览代码

  /**
   * 获取单例。
   *
   * @returns QuoteService 全局唯一实例
   */
  static getInstance(): QuoteService {
    if (QuoteService.instance === null) {
      QuoteService.instance = new QuoteService();
    }
    return QuoteService.instance;
  }

  /**
   * K线页进入时注册焦点（任意代码立即加入轮询集合），并立即触发一次补轮询。
   * 空代码或重复注册时静默忽略。
   *
   * @param code K线页正在查看的股票代码
   */
  registerFocus(code: string): void {
    if (code.length === 0 || this.focusCode === code) {
      return;
    }
    this.focusCode = code;
    this.kickImmediatePoll();
  }

  /**
   * K线页退出时清除焦点（仅当焦点仍为该代码时清除，防止串扰）。
   *
   * @param code 需要清除焦点的股票代码
   */
  clearFocus(code: string): void {
    if (this.focusCode === code) {
      this.focusCode = '';
    }
  }

  /**
   * 搜索页设置预览代码（整组替换，去重限 50）；变化时立即补轮询。
   * 预览代码使搜索结果列表能展示实时报价，退出搜索页后不再占用轮询额度。
   *
   * @param codes 搜索结果中的股票代码列表（按展示顺序）
   */
  setPreviewCodes(codes: string[]): void {
    const list: string[] = [];
    for (let i = 0; i < codes.length && list.length < QuoteService.PREVIEW_CAP; i++) {
      if (list.indexOf(codes[i]) < 0) {
        list.push(codes[i]);
      }
    }
    if (QuoteService.sameCodes(this.previewCodes, list)) {
      return;
    }
    this.previewCodes = list;
    this.kickImmediatePoll();
  }

  /**
   * 启动行情刷新（幂等）：先渲染模拟数据，服务器数据到达后自动替换。
   * 同时向桌面卡片服务注册行情提供者，使卡片与主进程共享同一份数据。
   */
  start(): void {
    if (this.started) {
      return;
    }
    this.started = true;
    // 桌面卡片数据经本服务提供（主进程内即服务器实时行情）
    WidgetService.getInstance().setQuoteProvider((code: string): StockQuote | null => {
      return this.getQuote(code);
    });
    this.tickOnce();
    this.timer = setInterval(() => {
      this.tickOnce();
    }, QuoteService.TICK_MS);
    this.startPolling();
  }

  /**
   * 停止刷新（清除 tick 与轮询定时器，重置启动标志）。
   * 当前应用生命周期内不会主动调用，保留用于测试与资源释放。
   */
  stop(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    if (this.pollTimer >= 0) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
    this.started = false;
  }

  /**
   * 单只行情查询。
   * 查询顺序：内部缓存（服务器/模拟数据）-> 模拟数据源实时计算兜底。
   *
   * @param code 股票代码（如 600036.SH）
   * @returns 命中的行情；代码未收录时返回 null
   */
  getQuote(code: string): StockQuote | null {
    const q = this.quoteMap.get(code);
    if (q !== undefined) {
      return q;
    }
    return MockDataService.getQuote(code);
  }

  /**
   * 全量快照：四大指数置顶（INDEXES 顺序），其余按行情到达顺序。
   * 快照即分发给监听器的数据形态，保证指数始终位于列表头部。
   *
   * @returns 指数在前、其余股票在后的行情数组
   */
  snapshot(): StockQuote[] {
    const result: StockQuote[] = [];
    for (let i = 0; i < StockUniverse.INDEXES.length; i++) {
      const q = this.quoteMap.get(StockUniverse.INDEXES[i].code);
      if (q !== undefined) {
        result.push(q);
      }
    }
    this.quoteMap.forEach((q: StockQuote, code: string) => {
      if (!StockUniverse.isIndexCode(code)) {
        result.push(q);
      }
    });
    return result;
  }

  /**
   * 添加行情快照监听器。
   * 每个刷新节拍（tick/轮询应用后）都会以最新快照回调；
 * 同一监听器重复添加会被多次回调，请勿重复注册。
   *
   * @param listener 监听回调，入参为全量快照
   */
  addListener(listener: (quotes: StockQuote[]) => void): void {
    this.listeners.push(listener);
  }

  /**
   * 移除行情快照监听器（页面 aboutToDisappear 时必须调用，防止泄漏）。
   *
   * @param listener 此前通过 addListener 注册的回调
   */
  removeListener(listener: (quotes: StockQuote[]) => void): void {
    const idx = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  /**
   * 启动服务器轮询：立即执行一次，随后按 POLL_MS 周期执行。
   */
  private startPolling(): void {
    this.pollOnce();
    this.pollTimer = setInterval(() => {
      this.pollOnce();
    }, QuoteService.POLL_MS);
  }

  /**
   * 轮询一次服务器实时行情（重入保护：上次未返回则跳过本次）；代码分块请求。
   *
   * 请求失败或空结果时计入失败次数；成功则重置失败计数并应用数据。
   * 异常（网络错误等）由 MarketApiService 内部吞掉并以空数组返回，
   * 本方法不再额外抛出。
   */
  private async pollOnce(): Promise<void> {
    if (this.polling) {
      return;
    }
    this.polling = true;
    try {
      const codes = this.collectPollCodes();
      if (codes.length === 0) {
        return;
      }
      const quotes: StockQuote[] = [];
      // 按 CHUNK_SIZE 分块请求，控制单请求 URL 长度与响应体大小
      for (let start = 0; start < codes.length; start += QuoteService.CHUNK_SIZE) {
        const chunk = codes.slice(start, start + QuoteService.CHUNK_SIZE);
        const rows = await MarketApiService.fetchQuotes(chunk);
        for (let i = 0; i < rows.length; i++) {
          quotes.push(rows[i]);
        }
        if (quotes.length >= QuoteService.MAX_POLL_CODES) {
          break;
        }
      }
      if (quotes.length > 0) {
        this.applyServerQuotes(quotes);
      } else {
        this.onServerPollFailed();
      }
    } finally {
      // 无论成功失败都释放重入标志，保证下个周期可继续轮询
      this.polling = false;
    }
  }

  /**
   * 立即补一次轮询（焦点/预览变化时）；重入保护由 pollOnce 自带。
   */
  private kickImmediatePoll(): void {
    this.pollOnce().catch(() => {
    });
  }

  /**
   * 汇总轮询集合：指数 -> 焦点 -> 自选 -> 启用规则条件代码 -> 搜索预览，去重并限量。
   * 优先级由插入顺序决定：指数恒在（首页横幅/卡片必需），其后依次为当前浏览焦点、
   * 自选股、启用中的提醒规则目标股与搜索预览结果，总量不超过 MAX_POLL_CODES。
   *
   * @returns 去重后的轮询代码列表
   */
  private collectPollCodes(): string[] {
    const codes: string[] = [];
    for (let i = 0; i < StockUniverse.INDEXES.length; i++) {
      codes.push(StockUniverse.INDEXES[i].code);
    }
    if (this.focusCode.length > 0 && codes.indexOf(this.focusCode) < 0) {
      codes.push(this.focusCode);
    }
    const watched = GroupService.getInstance().watchedCodes();
    for (let i = 0; i < watched.length; i++) {
      if (codes.indexOf(watched[i]) < 0) {
        codes.push(watched[i]);
      }
    }
    // 启用中的提醒规则：收集其全部条件的目标代码，保证规则评估有数据
    const rules = AlertEngine.getInstance().getRules();
    for (let i = 0; i < rules.length; i++) {
      if (!rules[i].enabled) {
        continue;
      }
      const conds = rules[i].conditions;
      for (let j = 0; j < conds.length; j++) {
        if (conds[j].stockCode.length > 0 && codes.indexOf(conds[j].stockCode) < 0) {
          codes.push(conds[j].stockCode);
        }
      }
    }
    for (let i = 0; i < this.previewCodes.length; i++) {
      if (codes.indexOf(this.previewCodes[i]) < 0) {
        codes.push(this.previewCodes[i]);
      }
    }
    if (codes.length > QuoteService.MAX_POLL_CODES) {
      return codes.slice(0, QuoteService.MAX_POLL_CODES);
    }
    return codes;
  }

  /**
   * 比较两组代码是否完全一致（顺序敏感）。
   *
   * @param a 代码列表一
   * @param b 代码列表二
   * @returns 长度与每个位置的元素均相同返回 true
   */
  private static sameCodes(a: string[], b: string[]): boolean {
    if (a.length !== b.length) {
      return false;
    }
    for (let i = 0; i < a.length; i++) {
      if (a[i] !== b[i]) {
        return false;
      }
    }
    return true;
  }

  /**
   * 应用服务器行情（服务器数据优先于模拟数据）。
   * 直接覆盖同代码缓存并重置失败计数；首次从模拟切换到服务器时记录日志。
   *
   * @param quotes 服务器返回的行情列表
   */
  private applyServerQuotes(quotes: StockQuote[]): void {
    this.serverFailCount = 0;
    for (let i = 0; i < quotes.length; i++) {
      this.quoteMap.set(quotes[i].stockCode, quotes[i]);
    }
    if (!this.serverAlive) {
      this.serverAlive = true;
      hilog.info(QuoteService.DOMAIN, QuoteService.TAG, 'server quotes active');
    }
    this.notify();
  }

  /**
   * 轮询失败计数；连续超阈值回退模拟数据。
   * 仅切换 serverAlive 状态并记日志，不立即清空缓存（旧数据继续展示直至被模拟数据更新）。
   */
  private onServerPollFailed(): void {
    this.serverFailCount++;
    if (this.serverFailCount >= QuoteService.SERVER_FAIL_LIMIT && this.serverAlive) {
      this.serverAlive = false;
      hilog.info(QuoteService.DOMAIN, QuoteService.TAG, 'server quotes lost, fallback to mock');
    }
  }

  /**
   * tick 节拍（每 TICK_MS 一次）：
   * 服务器不可用时以模拟数据补充缓存（时间戳更新的胜出，避免旧数据回退）；
   * 每 3 个 tick 触发一次桌面卡片全量推送；最后统一分发快照。
   */
  private tickOnce(): void {
    if (!this.serverAlive) {
      const quotes = MockDataService.getAllQuotes();
      for (let i = 0; i < quotes.length; i++) {
        const incoming = quotes[i];
        const existing = this.quoteMap.get(incoming.stockCode);
        // 仅当模拟数据比缓存更新时覆盖，防止服务器停更瞬间的数据回退
        if (existing === undefined || incoming.timestamp > existing.timestamp) {
          this.quoteMap.set(incoming.stockCode, incoming);
        }
      }
    }
    this.tickCount++;
    if (this.tickCount % 3 === 0) {
      WidgetService.getInstance().pushAllCards().catch(() => {
      });
    }
    this.notify();
  }

  /**
   * 分发最新快照给全部监听器。
   */
  private notify(): void {
    const snapshot = this.snapshot();
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i](snapshot);
    }
  }
}
