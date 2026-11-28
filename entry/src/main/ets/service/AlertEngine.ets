/**
 * @file AlertEngine.ets
 * @description 价格提醒引擎（单例）。负责提醒规则的内存管理与持久化、
 * 对 QuoteService 推送的实时行情进行逐条规则评估（60 秒触发冷却）、
 * 记录触发历史（上限 30 条），并在规则命中时调用 NotificationService
 * 发送通知。规则评估支持"任一满足 / 全部满足"两种逻辑组合。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { AlertCondition, AlertHistoryItem, AlertRule, ConditionType, LogicType } from '../model/AlertRule';
import { StockQuote } from '../model/StockQuote';
import { NotificationService } from './NotificationService';
import { FormatUtil } from '../utils/FormatUtil';

/** 持久化 JSON 中的单个条件原始结构 */
interface ConditionRaw {
  stockCode?: string;
  conditionType?: number;
  minValue?: number;
  maxValue?: number;
}

/** 持久化 JSON 中的单条规则原始结构 */
interface RuleRaw {
  id?: string;
  name?: string;
  logicType?: number;
  enabled?: boolean;
  conditions?: ConditionRaw[];
  createTime?: number;
  lastFireTime?: number;
}

/** 持久化 JSON 中的单条触发历史原始结构 */
interface HistoryRaw {
  ruleId?: string;
  ruleName?: string;
  stockCode?: string;
  stockName?: string;
  message?: string;
  fireTime?: number;
}

/**
 * 提醒引擎：规则持久化 + 实时评估（60秒冷却）+ 触发历史。
 *
 * 数据流：QuoteService 每次刷新行情 → onQuotes 入口 → evaluate 逐条
 * 评估启用中的规则 → 命中则更新冷却时间、记录历史并推送系统通知。
 *
 * 持久化：preferences('stock_store')，键 alertRules / alertHistory，
 * 均以 JSON 字符串形式存储，解析失败时按空数据降级。
 */
export class AlertEngine {
  private static instance: AlertEngine | null = null;
  private static readonly COOLDOWN_MS: number = 60000;  // 同一规则两次触发的最小间隔
  private static readonly MAX_HISTORY: number = 30;     // 触发历史保留上限（超出裁剪最旧记录）
  private prefs: preferences.Preferences | null = null; // 持久化存储（未初始化时为 null）
  private rules: AlertRule[] = [];                      // 全部提醒规则（内存态）
  private history: AlertHistoryItem[] = [];             // 触发历史（最新在前）
  private listeners: (() => void)[] = [];               // 规则/历史变更订阅者

  /**
   * 供 QuoteService 订阅的行情入口。
   * 以只读箭头函数属性暴露（保持 this 绑定），QuoteService 在
   * AppServices.init 中将其注册为行情监听器。
   */
  readonly onQuotes = (quotes: StockQuote[]): void => {
    this.evaluate(quotes);
  };

  /**
   * 获取单例。
   *
   * @returns AlertEngine 全局唯一实例
   */
  static getInstance(): AlertEngine {
    if (AlertEngine.instance === null) {
      AlertEngine.instance = new AlertEngine();
    }
    return AlertEngine.instance;
  }

  /**
   * 初始化并加载持久化数据（幂等：已初始化时直接返回）。
   * 从 preferences('stock_store') 读取 alertRules 与 alertHistory
   * 两个 JSON 键并解析为内存模型；解析或存储异常时静默降级为空数据。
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
      const storedRules = this.prefs.getSync('alertRules', '');
      if (typeof storedRules === 'string' && storedRules.length > 0) {
        this.rules = AlertEngine.parseRules(storedRules);
      }
      const storedHistory = this.prefs.getSync('alertHistory', '');
      if (typeof storedHistory === 'string' && storedHistory.length > 0) {
        this.history = AlertEngine.parseHistory(storedHistory);
      }
    } catch (err) {
      // 存储异常时降级：保持内存态为空，后续写入将被跳过
    }
  }

  /**
   * 获取全部规则（深拷贝，防止外部修改内存态）。
   *
   * @returns 规则列表副本
   */
  getRules(): AlertRule[] {
    const result: AlertRule[] = [];
    for (let i = 0; i < this.rules.length; i++) {
      result.push(AlertEngine.cloneRule(this.rules[i]));
    }
    return result;
  }

  /**
   * 按 id 查找规则。
   *
   * @param id 规则 ID
   * @returns 规则副本；未找到返回 null
   */
  getRule(id: string): AlertRule | null {
    for (let i = 0; i < this.rules.length; i++) {
      if (this.rules[i].id === id) {
        return AlertEngine.cloneRule(this.rules[i]);
      }
    }
    return null;
  }

  /**
   * 新建或更新规则（按 id 匹配）。
   * id 为空时视为新建：生成新 id 并记录创建时间；否则按 id 覆盖，
   * id 不存在时追加到列表末尾。保存后通知全部订阅者。
   *
   * @param rule 待保存的规则（新建时 id 须为空字符串）
   */
  saveRule(rule: AlertRule): void {
    if (rule.id.length === 0) {
      // 新建分支：生成唯一 id 并登记创建时间
      rule.id = AlertEngine.newId();
      rule.createTime = Date.now();
      this.rules.push(rule);
    } else {
      // 更新分支：按 id 定位覆盖，找不到则追加
      let found = false;
      for (let i = 0; i < this.rules.length; i++) {
        if (this.rules[i].id === rule.id) {
          this.rules[i] = rule;
          found = true;
          break;
        }
      }
      if (!found) {
        this.rules.push(rule);
      }
    }
    this.saveRules();
    this.notifyChanged();
  }

  /**
   * 按 id 删除规则。
   *
   * @param id 规则 ID
   */
  deleteRule(id: string): void {
    for (let i = 0; i < this.rules.length; i++) {
      if (this.rules[i].id === id) {
        this.rules.splice(i, 1);
        this.saveRules();
        this.notifyChanged();
        return;
      }
    }
  }

  /**
   * 启停规则。
   *
   * @param id      规则 ID
   * @param enabled 目标启用状态
   */
  setRuleEnabled(id: string, enabled: boolean): void {
    for (let i = 0; i < this.rules.length; i++) {
      if (this.rules[i].id === id) {
        this.rules[i].enabled = enabled;
        this.saveRules();
        this.notifyChanged();
        return;
      }
    }
  }

  /**
   * 获取触发历史（拷贝，最新在前）。
   *
   * @returns 历史列表副本（顺序与内存态一致：最新在前）
   */
  getHistory(): AlertHistoryItem[] {
    const result: AlertHistoryItem[] = [];
    for (let i = 0; i < this.history.length; i++) {
      const h = this.history[i];
      // 逐字段复制，避免外部引用到内部对象
      const item = new AlertHistoryItem();
      item.ruleId = h.ruleId;
      item.ruleName = h.ruleName;
      item.stockCode = h.stockCode;
      item.stockName = h.stockName;
      item.message = h.message;
      item.fireTime = h.fireTime;
      result.push(item);
    }
    return result;
  }

  /**
   * 清空触发历史。
   */
  clearHistory(): void {
    this.history = [];
    this.saveHistory();
    this.notifyChanged();
  }

  /**
   * 订阅规则/历史变更。
   *
   * @param listener 变更回调（无参）
   */
  subscribe(listener: () => void): void {
    this.listeners.push(listener);
  }

  /**
   * 取消订阅。
   *
   * @param listener 待移除的回调
   */
  unsubscribe(listener: () => void): void {
    const idx = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  /**
   * 通知全部订阅者（规则或历史发生变更时调用）。
   */
  private notifyChanged(): void {
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i]();
    }
  }

  /**
   * 规则评估：对一批行情逐条评估全部启用规则。
   * 评估顺序与短路条件：
   * 1. 跳过未启用或无条件体的规则；
   * 2. 跳过处于 60 秒冷却期内的规则；
   * 3. 逐条件取对应行情（涨跌幅或现价）判断是否落在 [min, max] 区间；
   * 4. 按 ANY（任一满足）/ ALL（全部满足）汇总触发结果；
   * 5. 命中后更新冷却时间、记录历史并发送通知。
   * 规则变化（冷却时间更新）与触发分别落盘，减少不必要的写放大。
   *
   * @param quotes QuoteService 推送的最新一批行情
   */
  private evaluate(quotes: StockQuote[]): void {
    const now = Date.now();
    let rulesChanged = false;
    let fired = false;
    for (let i = 0; i < this.rules.length; i++) {
      const rule = this.rules[i];
      // 未启用、无条件体或在冷却期内的规则直接跳过
      if (!rule.enabled || rule.conditions.length === 0) {
        continue;
      }
      if (now - rule.lastFireTime < AlertEngine.COOLDOWN_MS) {
        continue;
      }
      const metQuotes: StockQuote[] = [];  // 命中条件涉及的行情（去重，用于通知文案）
      let allMet = true;                   // 是否全部条件满足
      let anyMet = false;                  // 是否任一条件满足
      for (let j = 0; j < rule.conditions.length; j++) {
        const cond = rule.conditions[j];
        const q = AlertEngine.findQuote(quotes, cond.stockCode);
        let met = false;
        if (q !== null) {
          // 按条件类型取值：涨跌幅条件取 changePercent，价格条件取现价
          const value = cond.conditionType === ConditionType.PERCENT ? q.changePercent : q.currentPrice;
          // min/max 可能被用户倒置输入，取包络区间兜底
          const lo = Math.min(cond.minValue, cond.maxValue);
          const hi = Math.max(cond.minValue, cond.maxValue);
          met = value >= lo && value <= hi;
        }
        if (met) {
          anyMet = true;
          if (q !== null && !AlertEngine.containsQuote(metQuotes, q.stockCode)) {
            metQuotes.push(q);
          }
        } else {
          allMet = false;
        }
      }
      // ANY 逻辑任一满足即触发；ALL 逻辑要求全部满足
      const triggered = rule.logicType === LogicType.ANY ? anyMet : allMet;
      if (triggered) {
        rule.lastFireTime = now;  // 进入冷却期
        rulesChanged = true;
        this.fireRule(rule, metQuotes);
        fired = true;
      }
    }
    if (rulesChanged) {
      this.saveRules();
    }
    if (fired) {
      this.saveHistory();
      this.notifyChanged();
    }
  }

  /**
   * 触发落地：生成历史记录（最新在最前、上限 30 条裁剪）并推送通知。
   * 通知文案取前 3 只命中股票的"名称 + 带符号涨跌幅"；无命中行情时
   * 退化为"规则名 已触发"。
   *
   * @param rule      命中的规则
   * @param metQuotes 命中条件涉及的去重行情列表
   */
  private fireRule(rule: AlertRule, metQuotes: StockQuote[]): void {
    // 组装通知摘要：最多取 3 只命中股票
    const parts: string[] = [];
    for (let i = 0; i < metQuotes.length && i < 3; i++) {
      parts.push(metQuotes[i].stockName + ' ' + FormatUtil.signedPercent(metQuotes[i].changePercent));
    }
    const item = new AlertHistoryItem();
    item.ruleId = rule.id;
    item.ruleName = rule.name;
    item.stockCode = metQuotes.length > 0 ? metQuotes[0].stockCode : '';
    item.stockName = metQuotes.length > 0 ? metQuotes[0].stockName : '';
    item.message = parts.length > 0 ? parts.join('；') : rule.name + ' 已触发';
    item.fireTime = Date.now();
    // 新纪录插到最前并裁剪到上限
    this.history.splice(0, 0, item);
    if (this.history.length > AlertEngine.MAX_HISTORY) {
      this.history.splice(AlertEngine.MAX_HISTORY);
    }
    NotificationService.sendAlert(rule.name, metQuotes);
  }

  /**
   * 在行情列表中按代码查找。
   *
   * @param quotes 行情列表
   * @param code   股票代码
   * @returns 匹配的行情；未找到返回 null
   */
  private static findQuote(quotes: StockQuote[], code: string): StockQuote | null {
    for (let i = 0; i < quotes.length; i++) {
      if (quotes[i].stockCode === code) {
        return quotes[i];
      }
    }
    return null;
  }

  /**
   * 判断行情列表是否已包含指定代码（用于 metQuotes 去重）。
   *
   * @param quotes 行情列表
   * @param code   股票代码
   * @returns 已包含返回 true
   */
  private static containsQuote(quotes: StockQuote[], code: string): boolean {
    for (let i = 0; i < quotes.length; i++) {
      if (quotes[i].stockCode === code) {
        return true;
      }
    }
    return false;
  }

  /**
   * 规则列表序列化并落盘（put + flush，失败静默）。
   */
  private saveRules(): void {
    const prefs = this.prefs;
    if (prefs === null) {
      return;
    }
    prefs.put('alertRules', JSON.stringify(this.rules)).then(() => {
      return prefs.flush();
    }).catch(() => {
    });
  }

  /**
   * 触发历史序列化并落盘（put + flush，失败静默）。
   */
  private saveHistory(): void {
    const prefs = this.prefs;
    if (prefs === null) {
      return;
    }
    prefs.put('alertHistory', JSON.stringify(this.history)).then(() => {
      return prefs.flush();
    }).catch(() => {
    });
  }

  /**
   * 解析持久化的规则 JSON。
   * 逐字段校验类型并回退默认值；仅保留 id 与 name 均非空的记录，
   * 条体中代码为空的条件被丢弃。
   *
   * @param text JSON 文本
   * @returns 解析出的规则列表（非法文本返回空数组）
   */
  private static parseRules(text: string): AlertRule[] {
    try {
      const raw = JSON.parse(text) as RuleRaw[];
      if (!Array.isArray(raw)) {
        return [];
      }
      const result: AlertRule[] = [];
      for (let i = 0; i < raw.length; i++) {
        const r = raw[i];
        if (r === null || typeof r !== 'object') {
          continue;
        }
        const rule = new AlertRule();
        rule.id = typeof r.id === 'string' ? r.id : '';
        rule.name = typeof r.name === 'string' ? r.name : '';
        // logicType 仅识别 ANY，其余一律按 ALL 兜底
        rule.logicType = r.logicType === LogicType.ANY ? LogicType.ANY : LogicType.ALL;
        rule.enabled = r.enabled === true;
        rule.createTime = typeof r.createTime === 'number' ? r.createTime : 0;
        rule.lastFireTime = typeof r.lastFireTime === 'number' ? r.lastFireTime : 0;
        if (Array.isArray(r.conditions)) {
          for (let j = 0; j < r.conditions.length; j++) {
            const c = r.conditions[j];
            if (c === null || typeof c !== 'object') {
              continue;
            }
            const cond = new AlertCondition();
            cond.stockCode = typeof c.stockCode === 'string' ? c.stockCode : '';
            // conditionType 仅识别 PERCENT，其余按 PRICE 兜底
            cond.conditionType = c.conditionType === ConditionType.PERCENT ? ConditionType.PERCENT : ConditionType.PRICE;
            cond.minValue = typeof c.minValue === 'number' ? c.minValue : 0;
            cond.maxValue = typeof c.maxValue === 'number' ? c.maxValue : 0;
            if (cond.stockCode.length > 0) {
              rule.conditions.push(cond);
            }
          }
        }
        // id 与 name 均有效才收录该规则
        if (rule.id.length > 0 && rule.name.length > 0) {
          result.push(rule);
        }
      }
      return result;
    } catch (err) {
      return [];
    }
  }

  /**
   * 解析持久化的触发历史 JSON。
   * 逐字段校验类型并回退默认值；仅保留 ruleName 非空的记录。
   *
   * @param text JSON 文本
   * @returns 解析出的历史列表（非法文本返回空数组）
   */
  private static parseHistory(text: string): AlertHistoryItem[] {
    try {
      const raw = JSON.parse(text) as HistoryRaw[];
      if (!Array.isArray(raw)) {
        return [];
      }
      const result: AlertHistoryItem[] = [];
      for (let i = 0; i < raw.length; i++) {
        const r = raw[i];
        if (r === null || typeof r !== 'object') {
          continue;
        }
        const item = new AlertHistoryItem();
        item.ruleId = typeof r.ruleId === 'string' ? r.ruleId : '';
        item.ruleName = typeof r.ruleName === 'string' ? r.ruleName : '';
        item.stockCode = typeof r.stockCode === 'string' ? r.stockCode : '';
        item.stockName = typeof r.stockName === 'string' ? r.stockName : '';
        item.message = typeof r.message === 'string' ? r.message : '';
        item.fireTime = typeof r.fireTime === 'number' ? r.fireTime : 0;
        if (item.ruleName.length > 0) {
          result.push(item);
        }
      }
      return result;
    } catch (err) {
      return [];
    }
  }

  /**
   * 深拷贝规则（含条件数组），用于对外返回时隔离内存态。
   *
   * @param rule 源规则
   * @returns 规则副本
   */
  private static cloneRule(rule: AlertRule): AlertRule {
    const r = new AlertRule();
    r.id = rule.id;
    r.name = rule.name;
    r.logicType = rule.logicType;
    r.enabled = rule.enabled;
    r.createTime = rule.createTime;
    r.lastFireTime = rule.lastFireTime;
    for (let i = 0; i < rule.conditions.length; i++) {
      const c = new AlertCondition();
      c.stockCode = rule.conditions[i].stockCode;
      c.conditionType = rule.conditions[i].conditionType;
      c.minValue = rule.conditions[i].minValue;
      c.maxValue = rule.conditions[i].maxValue;
      r.conditions.push(c);
    }
    return r;
  }

  /**
   * 生成规则唯一 ID：'a' + 时间戳36进制 + 5位随机数36进制。
   *
   * @returns 唯一 ID 字符串
   */
  static newId(): string {
    return 'a' + Date.now().toString(36) + Math.floor(Math.random() * 100000).toString(36);
  }
}
