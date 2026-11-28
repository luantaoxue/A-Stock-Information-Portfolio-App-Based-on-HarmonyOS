/**
 * @file MockDataService.ets
 * @description 确定性模拟数据源（静态工具类）。以 (代码, 日期, 时间桶)
 * 为随机种子生成可复现的行情与K线数据：同一时刻任何入口（轮询兜底、
 * K线页即时渲染、桌面卡片）取值完全一致，保证多页面数据自洽。
 * 盘中价格采用"5 秒一桶"的随机游走并叠加均值回归；历史K线由种子
 * 递推生成且最近一日收盘价锚定 basePrice。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { StockQuote } from '../model/StockQuote';
import { KLineData, KLinePeriod } from '../model/KLineData';
import { StockDef, StockUniverse } from '../model/StockUniverse';
import { DateUtil } from '../utils/DateUtil';

/**
 * 简单可复现随机数（LCG 线性同余生成器），同一种子产出一致序列。
 * 不使用 Math.random，保证模拟数据在任意设备、任意时刻可精确复现。
 */
class SeededRandom {
  private seed: number = 1;

  /**
   * 构造随机源；种子 0 视为非法并回退为 1。
   *
   * @param seed 非负整数种子
   */
  constructor(seed: number) {
    let s = seed >>> 0;
    if (s === 0) {
      s = 1;
    }
    this.seed = s;
  }

  /**
   * 产生下一个 [0, 1) 区间的伪随机数并推进内部状态。
   *
   * @returns [0, 1) 区间伪随机浮点数
   */
  next(): number {
    this.seed = (this.seed * 1664525 + 1013904223) % 4294967296;
    return this.seed / 4294967296;
  }
}

/** 今日盘中快照（内部使用）：模拟当日已产生的价格轨迹与量能累计 */
class TodaySnapshot {
  open: number = 0;      // 开盘价
  price: number = 0;     // 当前价（最新桶收盘）
  high: number = 0;      // 全日最高价
  low: number = 0;       // 全日最低价
  volume: number = 0;    // 累计成交量（手）
  turnover: number = 0;  // 累计成交额（元）
}

/**
 * 确定性模拟数据源：同一(代码,日期,时间)总是得到相同数据。
 *
 * 数据生成方式：
 * - 实时行情：按当日时间桶（5 秒/桶）从开盘价开始随机游走，逐步累计高低价与量能；
 * - 日K：历史交易日由种子递推生成（最近一日收盘价 = basePrice），今日K线接续盘中快照；
 * - 周/月K：由足够数量的日K按周/月聚合键分组聚合得到。
 */
export class MockDataService {
  static readonly BUCKET_MS: number = 5000;              // 5秒一桶（时间粒度，也是可复现的最小单位）
  private static readonly STEPS_PER_DAY: number = 17280; // 24h*720（全天桶数，用于均摊日成交量）
  private static readonly REVERT: number = 0.001;        // 均值回归系数（价格向 basePrice 收敛的力度）

  /**
   * 字符串哈希（djb2 算法），将"代码#日期键"映射为随机种子。
   *
   * @param str 待哈希字符串
   * @returns 32 位无符号哈希值
   */
  private static hash(str: string): number {
    let h: number = 5381;
    for (let i = 0; i < str.length; i++) {
      h = ((h << 5) + h + str.charCodeAt(i)) >>> 0;
    }
    return h;
  }

  /**
   * 日基准成交量（手）：指数与个股量级不同，用于均摊每桶成交量。
   *
   * @param def 证券定义
   * @returns 日基准成交量（手）
   */
  private static baseDailyVolume(def: StockDef): number {
    return def.isIndex ? 100000000 : 20000000;
  }

  /**
   * 实时行情。
   * 依据当前时间计算当日已完成的全部价格桶，返回截至此刻的行情快照。
   *
   * @param code 股票代码（须在 StockUniverse.ALL 中，否则返回 null）
   * @returns 模拟行情；代码未收录返回 null
   */
  static getQuote(code: string): StockQuote | null {
    const def = StockUniverse.findByCode(code);
    if (def === null) {
      return null;
    }
    const now = Date.now();
    const snap = MockDataService.buildTodaySnapshot(def, now);
    const q = new StockQuote();
    q.stockCode = def.code;
    q.stockName = def.name;
    q.isIndex = def.isIndex;
    q.currentPrice = snap.price;
    q.openPrice = snap.open;
    q.highPrice = snap.high;
    q.lowPrice = snap.low;
    q.preClosePrice = def.basePrice;
    q.volume = snap.volume;
    q.turnover = snap.turnover;
    q.changePercent = q.calcChangePercent();
    q.timestamp = now;
    return q;
  }

  /**
   * 批量实时行情（getQuote 的批量封装，自动跳过未收录代码）。
   *
   * @param codes 股票代码列表
   * @returns 模拟行情列表（仅包含已收录代码）
   */
  static getQuotes(codes: string[]): StockQuote[] {
    const result: StockQuote[] = [];
    for (let i = 0; i < codes.length; i++) {
      const q = MockDataService.getQuote(codes[i]);
      if (q !== null) {
        result.push(q);
      }
    }
    return result;
  }

  /**
   * 全部股票与指数行情（INDEXES + 12 只股票，即 StockUniverse.ALL）。
   *
   * @returns 全部内置证券的模拟行情
   */
  static getAllQuotes(): StockQuote[] {
    const codes: string[] = [];
    for (let i = 0; i < StockUniverse.ALL.length; i++) {
      codes.push(StockUniverse.ALL[i].code);
    }
    return MockDataService.getQuotes(codes);
  }

  /**
   * 日K（含今日实时K线），返回恰好 count 根。
   * 前 count-1 根为历史交易日（种子递推），最后一根为今日盘中快照。
   *
   * @param code  股票代码
   * @param count K线数量
   * @returns 按时间升序的日K列表；代码未收录或 count<=0 返回空数组
   */
  static getDailyKLines(code: string, count: number): KLineData[] {
    if (count <= 0) {
      return [];
    }
    const def = StockUniverse.findByCode(code);
    if (def === null) {
      return [];
    }
    const now = Date.now();
    const hist = MockDataService.genHistoryDays(def, count - 1, now);
    const snap = MockDataService.buildTodaySnapshot(def, now);
    // 今日K线接续盘中快照，保证日K最后一根与实时行情一致
    const today = new KLineData();
    today.date = DateUtil.formatDate(now);
    today.open = snap.open;
    today.high = snap.high;
    today.low = snap.low;
    today.close = snap.price;
    today.volume = snap.volume;
    today.amount = snap.turnover;
    hist.push(today);
    return hist;
  }

  /**
   * 周K（由日K聚合，最后一根与实时价同步）。
   * 取 weekCount*5+12 根日K保证聚合后每周均有足够交易日，再裁剪到指定数量。
   *
   * @param code      股票代码
   * @param weekCount 周K数量
   * @returns 按时间升序的周K列表；参数非法或代码未收录返回空数组
   */
  static getWeeklyKLines(code: string, weekCount: number): KLineData[] {
    if (weekCount <= 0) {
      return [];
    }
    const daily = MockDataService.getDailyKLines(code, weekCount * 5 + 12);
    const weekly = MockDataService.aggregateDaily(daily, KLinePeriod.WEEKLY);
    return MockDataService.lastN(weekly, weekCount);
  }

  /**
   * 月K（由日K聚合，最后一根与实时价同步）。
   * 取 monthCount*22+35 根日K（每月约 22 个交易日）保证聚合完整性。
   *
   * @param code       股票代码
   * @param monthCount 月K数量
   * @returns 按时间升序的月K列表；参数非法或代码未收录返回空数组
   */
  static getMonthlyKLines(code: string, monthCount: number): KLineData[] {
    if (monthCount <= 0) {
      return [];
    }
    const daily = MockDataService.getDailyKLines(code, monthCount * 22 + 35);
    const monthly = MockDataService.aggregateDaily(daily, KLinePeriod.MONTHLY);
    return MockDataService.lastN(monthly, monthCount);
  }

  /**
   * 今日盘中随机游走（5秒步进，带均值回归）。
   * 种子为 hash(代码#当日键)，从开盘价起逐桶推进到当前时间桶，
   * 同日同时刻重放结果完全一致。
   *
   * @param def 证券定义
   * @param now 当前毫秒时间戳
   * @returns 截至当前时刻的盘中快照
   */
  private static buildTodaySnapshot(def: StockDef, now: number): TodaySnapshot {
    const d = new Date(now);
    const dayKey = DateUtil.dayKeyOfDate(d);
    // 当日已过去的毫秒数 -> 当前所处的桶序号
    const msOfDay = ((d.getHours() * 60 + d.getMinutes()) * 60 + d.getSeconds()) * 1000 + d.getMilliseconds();
    const bucket = Math.floor(msOfDay / MockDataService.BUCKET_MS);
    const rng = new SeededRandom(MockDataService.hash(def.code + '#' + dayKey));
    const gap = (rng.next() - 0.5) * 0.01;  // 开盘价相对基准价的随机缺口（±0.5%）
    const snap = new TodaySnapshot();
    snap.open = def.basePrice * (1 + gap);
    snap.price = snap.open;
    snap.high = snap.open;
    snap.low = snap.open;
    const perStep = MockDataService.baseDailyVolume(def) / MockDataService.STEPS_PER_DAY;
    for (let i = 0; i <= bucket; i++) {
      // 每桶变动 = 随机扰动（受波动率约束）+ 均值回归项（偏离基准价越远拉回越强）
      const chg = (rng.next() - 0.5) * 2 * def.volatility +
        (def.basePrice - snap.price) / snap.price * MockDataService.REVERT;
      snap.price = snap.price * (1 + chg);
      if (snap.price > snap.high) {
        snap.high = snap.price;
      }
      if (snap.price < snap.low) {
        snap.low = snap.price;
      }
      // 桶成交量在均值上下随机波动，成交额按桶内均价近似
      const sv = perStep * (0.5 + rng.next());
      snap.volume += sv;
      snap.turnover += sv * 100 * snap.price;
    }
    return snap;
  }

  /**
   * 生成 count 个历史交易日（不含今天，时间升序）；最近一日收盘价 = basePrice。
   * 采用"由今溯昔"递推：以昨天收盘为 basePrice 锚点，向历史方向按种子
   * 随机拆分出每日收盘，再由相邻收盘生成开高低影线。
   *
   * @param def  证券定义
   * @param days 历史交易日数量（不含今日）
   * @param now  当前毫秒时间戳
   * @returns 时间升序的历史日K列表
   */
  private static genHistoryDays(def: StockDef, days: number, now: number): KLineData[] {
    if (days <= 0) {
      return [];
    }
    // 从今天起向前收集 days 个交易日（跳过周末）
    const dates: Date[] = [];
    let cursor = new Date(now);
    while (dates.length < days) {
      cursor = DateUtil.prevTradingDay(cursor);
      dates.push(new Date(cursor.getTime()));
    }
    // closes[i] 对应 dates[i]（i=0 为昨天），由近及远随机拆分收盘价
    const closes: number[] = [];
    for (let i = 0; i < days; i++) {
      closes.push(0);
    }
    closes[0] = def.basePrice;
    for (let i = 1; i < days; i++) {
      const rng = new SeededRandom(MockDataService.hash(def.code + '#' + DateUtil.dayKeyOfDate(dates[i])));
      const chg = (rng.next() - 0.5) * 0.04;
      closes[i] = closes[i - 1] / (1 + chg);
    }
    // 由新到旧构建K线，再反转为时间升序
    const result: KLineData[] = [];
    for (let i = 0; i < days; i++) {
      const prevClose = i < days - 1 ? closes[i + 1] : closes[i]; // 前一交易日收盘（无则用自身）
      const rng = new SeededRandom(MockDataService.hash(def.code + '#' + DateUtil.dayKeyOfDate(dates[i])));
      const gap = (rng.next() - 0.5) * 0.01;                       // 开盘缺口 ±0.5%
      const open = prevClose * (1 + gap);
      const close = closes[i];
      const high = Math.max(open, close) * (1 + rng.next() * 0.012); // 上影最高 +1.2%
      const low = Math.min(open, close) * (1 - rng.next() * 0.012);  // 下影最低 -1.2%
      const vol = MockDataService.baseDailyVolume(def) * (0.6 + rng.next() * 0.8);
      const amount = ((open + high + low + close) / 4) * 100 * vol;  // 均价口径估算成交额
      const k = new KLineData();
      k.date = DateUtil.formatDate(dates[i].getTime());
      k.open = open;
      k.high = high;
      k.low = low;
      k.close = close;
      k.volume = vol;
      k.amount = amount;
      result.push(k);
    }
    result.reverse();
    return result;
  }

  /**
   * 按周/月聚合日K。
   * 以周/月聚合键分组，组内首日开价为开盘、末日收盘为收盘，高低价取极值，
   * 量额累加；输出顺序与输入一致（时间升序）。
   *
   * @param daily  日K列表（时间升序）
   * @param period 目标周期（WEEKLY 或 MONTHLY）
   * @returns 聚合后的K线列表
   */
  private static aggregateDaily(daily: KLineData[], period: KLinePeriod): KLineData[] {
    const result: KLineData[] = [];
    let curKey = '';
    let cur: KLineData | null = null;
    for (let i = 0; i < daily.length; i++) {
      const d = DateUtil.parseDate(daily[i].date);
      const key = period === KLinePeriod.WEEKLY ? DateUtil.weekKeyOfDate(d) : DateUtil.monthKeyOfDate(d);
      if (cur === null || key !== curKey) {
        // 新周期：落盘上一组，开新组
        if (cur !== null) {
          result.push(cur);
        }
        curKey = key;
        cur = new KLineData();
        cur.date = daily[i].date;
        cur.open = daily[i].open;
        cur.high = daily[i].high;
        cur.low = daily[i].low;
        cur.close = daily[i].close;
        cur.volume = daily[i].volume;
        cur.amount = daily[i].amount;
      } else {
        // 同周期：收盘覆盖、极值扩张、量额累加
        cur.close = daily[i].close;
        if (daily[i].high > cur.high) {
          cur.high = daily[i].high;
        }
        if (daily[i].low < cur.low) {
          cur.low = daily[i].low;
        }
        cur.volume += daily[i].volume;
        cur.amount += daily[i].amount;
      }
    }
    if (cur !== null) {
      result.push(cur);
    }
    return result;
  }

  /**
   * 取最后 n 根（超出范围时原样返回全部）。
   *
   * @param list K线列表
   * @param n    期望保留的数量
   * @returns 尾部 n 根K线
   */
  private static lastN(list: KLineData[], n: number): KLineData[] {
    if (n <= 0) {
      return [];
    }
    if (list.length <= n) {
      return list;
    }
    return list.slice(list.length - n);
  }
}
