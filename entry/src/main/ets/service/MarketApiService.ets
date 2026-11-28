/**
 * @file MarketApiService.ets
 * @description 本地行情服务器的 HTTP 客户端（静态工具类）。
 * 封装三类接口：/quotes 批量实时行情、/kline 历史K线（日/周/月）、
 * /stocks 全A股清单；支持多地址故障转移（模拟器 10.0.2.2 与局域网 IP），
 * 并负责服务器代码格式（sh600036）与应用代码格式（600036.SH）的互转。
 * 所有请求失败均返回空结果，由调用方（QuoteService / KLinePage /
 * StockDirectoryService）回退模拟数据或保留现状。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { StockQuote } from '../model/StockQuote';
import { StockUniverse } from '../model/StockUniverse';
import { DirectoryEntry } from '../model/DirectoryEntry';
import { KLineData, KLinePeriod } from '../model/KLineData';

/** 服务器 /quotes 返回的单条行情（数值可能为 number 或字符串） */
interface RawQuoteRow {
  symbol?: string;
  name?: string;
  code?: string;
  price?: number | string;
  prev_close?: number | string;
  open?: number | string;
  high?: number | string;
  low?: number | string;
  volume_lots?: number | string;
  change?: number | string;
  change_pct?: number | string;
  amount_10k?: number | string;
  turnover_rate?: number | string;
  timestamp?: string;
}

/** 服务器 /quotes 响应 */
interface RawQuotesResponse {
  count?: number;
  cache_hits?: number;
  cache_misses?: number;
  ttl_seconds?: number;
  data?: RawQuoteRow[];
}

/** 服务器 /kline 返回的单根K线（数值可能为 number 或字符串） */
interface RawKLineRow {
  date?: string;
  open?: number | string;
  high?: number | string;
  low?: number | string;
  close?: number | string;
  volume_lots?: number | string;
  amount?: number | string;
}

/** 服务器 /kline 响应 */
interface RawKLineResponse {
  symbol?: string;
  period?: string;
  count?: number;
  cache?: string;
  ttl_seconds?: number;
  data?: RawKLineRow[];
}

/** 服务器 /stocks 返回的单条清单记录 */
interface RawStockRow {
  code?: string;
  name?: string;
}

/** 服务器 /stocks 响应 */
interface RawStocksResponse {
  count?: number;
  cache?: string;
  ttl_seconds?: number;
  data?: RawStockRow[];
}

/**
 * 本地行情服务器客户端：HTTP轮询实时行情（腾讯财经数据源）。
 * 多地址故障转移（模拟器 10.0.2.2 / 局域网 IP），失败返回空数组由调用方回退模拟数据。
 *
 * 约定：
 * - 服务器 symbol 格式为"市场前缀+数字"（如 sh600036），应用内部统一为"数字.市场"（如 600036.SH）；
 * - 服务器成交量单位为"手"、成交额单位为"万元"，转换为应用的"手/元"口径。
 */
export class MarketApiService {
  private static readonly DOMAIN: number = 0x0203;  // hilog 日志域
  private static readonly TAG: string = 'MarketApi'; // hilog 标签
  // 模拟器经 10.0.2.2 访问宿主机；真机请改用电脑局域网 IP
  private static readonly BASE_URLS: string[] = [
    'http://10.0.2.2:8000',
    'http://10.126.57.41:8000'
  ];
  private static readonly CONNECT_TIMEOUT: number = 4000; // 连接超时（毫秒）
  private static readonly READ_TIMEOUT: number = 8000;    // 读取超时（毫秒）
  private static activeBase: string = '';                 // 最近一次请求成功的基地址（优先复用）

  /**
   * 应用代码转服务器代码：600036.SH -> sh600036（服务器/腾讯格式）。
   * 不带市场后缀的代码原样返回。
   *
   * @param code 应用内部代码
   * @returns 服务器 symbol 格式代码
   */
  static toServerSymbol(code: string): string {
    const dot = code.indexOf('.');
    if (dot <= 0 || dot + 1 >= code.length) {
      return code;
    }
    return code.substring(dot + 1).toLowerCase() + code.substring(0, dot);
  }

  /**
   * 服务器代码转应用代码：sh600036 / bj430047 -> 600036.SH / 430047.BJ（应用格式）。
   * 非法格式（前缀非 SH/SZ/BJ 或长度不足）原样返回。
   *
   * @param symbol 服务器 symbol 格式代码
   * @returns 应用内部代码
   */
  static fromServerSymbol(symbol: string): string {
    if (symbol.length > 2) {
      const market = symbol.substring(0, 2).toUpperCase();
      const num = symbol.substring(2);
      if (market === 'SH' || market === 'SZ' || market === 'BJ') {
        return num + '.' + market;
      }
    }
    return symbol;
  }

  /**
   * 批量拉取实时行情；失败返回空数组（调用方回退模拟数据）。
   * 入参代码自动转换为服务器 symbol 格式并拼接为 /quotes?symbols=... 请求。
   *
   * @param codes 应用内部代码列表
   * @returns 解析成功的 StockQuote 列表（fromServer 为 true）；失败或无数据返回空数组
   */
  static async fetchQuotes(codes: string[]): Promise<StockQuote[]> {
    if (codes.length === 0) {
      return [];
    }
    const symbols: string[] = [];
    for (let i = 0; i < codes.length; i++) {
      symbols.push(MarketApiService.toServerSymbol(codes[i]));
    }
    const text = await MarketApiService.requestText('/quotes?symbols=' + symbols.join(','));
    if (text === null) {
      return [];
    }
    return MarketApiService.parseQuotes(text);
  }

  /**
   * 拉取历史K线（日/周/月）；失败返回空数组（调用方回退模拟数据）。
   *
   * @param code   应用内部代码
   * @param period K线周期（DAILY/WEEKLY/MONTHLY，映射为 day/week/month 参数）
   * @param count  请求K线数量
   * @returns 按时间升序的 KLineData 列表；失败返回空数组
   */
  static async fetchKLines(code: string, period: KLinePeriod, count: number): Promise<KLineData[]> {
    const symbol = MarketApiService.toServerSymbol(code);
    const periodStr = MarketApiService.serverPeriod(period);
    const path = '/kline?symbol=' + symbol + '&period=' + periodStr + '&count=' + count;
    const text = await MarketApiService.requestText(path);
    if (text === null) {
      return [];
    }
    const klines = MarketApiService.parseKLines(text);
    hilog.info(MarketApiService.DOMAIN, MarketApiService.TAG,
      'kline %{public}s %{public}s rows=%{public}d', symbol, periodStr, klines.length);
    return klines;
  }

  /**
   * 拉取全A股清单（服务器 /stocks，24h缓存）；失败返回空数组（调用方保留现有目录）。
   * 服务器侧已做 24 小时缓存，客户端解析后返回轻量的 DirectoryEntry 列表。
   *
   * @returns 目录条目列表；失败返回空数组
   */
  static async fetchStockList(): Promise<DirectoryEntry[]> {
    const text = await MarketApiService.requestText('/stocks');
    if (text === null) {
      return [];
    }
    let payload: RawStocksResponse;
    try {
      payload = JSON.parse(text) as RawStocksResponse;
    } catch (err) {
      return [];
    }
    if (payload === null || typeof payload !== 'object') {
      return [];
    }
    const rows = payload.data;
    if (rows === undefined || !Array.isArray(rows) || rows.length === 0) {
      return [];
    }
    const result: DirectoryEntry[] = [];
    for (let i = 0; i < rows.length; i++) {
      const r = rows[i];
      if (r === null || typeof r !== 'object') {
        continue;
      }
      const code = r.code;
      const name = r.name;
      if (typeof code !== 'string' || code.length === 0) {
        continue;
      }
      if (typeof name !== 'string' || name.length === 0) {
        continue;
      }
      const e = new DirectoryEntry();
      e.code = code;
      e.name = name;
      result.push(e);
    }
    hilog.info(MarketApiService.DOMAIN, MarketApiService.TAG,
      'stocks rows=%{public}d cache=%{public}s', result.length,
      typeof payload.cache === 'string' ? payload.cache : '');
    return result;
  }

  /**
   * KLinePeriod -> 服务器周期参数。
   *
   * @param p K线周期枚举
   * @returns 服务器参数字符串（day/week/month）
   */
  private static serverPeriod(p: KLinePeriod): string {
    if (p === KLinePeriod.WEEKLY) {
      return 'week';
    }
    if (p === KLinePeriod.MONTHLY) {
      return 'month';
    }
    return 'day';
  }

  /**
   * 多地址故障转移：优先上次成功地址。
   * 按候选地址顺序逐个尝试 GET 请求，命中即记录 activeBase 并返回响应文本；
   * 全部失败时清空 activeBase 并返回 null。
   *
   * @param pathAndQuery 含路径与查询串的请求片段（如 /quotes?symbols=sh600036）
   * @returns 响应文本；全部地址失败返回 null
   */
  private static async requestText(pathAndQuery: string): Promise<string | null> {
    // 候选地址 = 上次成功地址优先 + 其余基地址（去重保序）
    const bases: string[] = [];
    if (MarketApiService.activeBase.length > 0) {
      bases.push(MarketApiService.activeBase);
    }
    for (let i = 0; i < MarketApiService.BASE_URLS.length; i++) {
      if (MarketApiService.BASE_URLS[i] !== MarketApiService.activeBase) {
        bases.push(MarketApiService.BASE_URLS[i]);
      }
    }
    for (let i = 0; i < bases.length; i++) {
      const text = await MarketApiService.tryRequest(bases[i] + pathAndQuery);
      if (text !== null) {
        MarketApiService.activeBase = bases[i];
        return text;
      }
    }
    MarketApiService.activeBase = '';
    return null;
  }

  /**
   * 发送单次 GET 请求。
   * 非 200 响应、空结果、连接或读取异常一律返回 null（含日志），
   * 请求结束无论成败都销毁 HTTP 客户端释放资源。
   *
   * @param url 完整请求地址
   * @returns 响应文本；失败返回 null
   */
  private static async tryRequest(url: string): Promise<string | null> {
    const client = http.createHttp();
    try {
      const resp = await client.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: MarketApiService.CONNECT_TIMEOUT,
        readTimeout: MarketApiService.READ_TIMEOUT
      });
      if (resp.responseCode !== 200) {
        hilog.warn(MarketApiService.DOMAIN, MarketApiService.TAG,
          'http %{public}d: %{public}s', resp.responseCode, url);
        return null;
      }
      const result = resp.result;
      if (typeof result !== 'string' || result.length === 0) {
        return null;
      }
      return result;
    } catch (error) {
      const e = error as BusinessError;
      hilog.warn(MarketApiService.DOMAIN, MarketApiService.TAG, 'http fail: %{public}s', e.message);
      return null;
    } finally {
      client.destroy();
    }
  }

  /**
   * 解析 /quotes 响应为StockQuote列表；无效响应返回空数组。
   *
   * @param text 服务器响应文本（JSON）
   * @returns 行情列表（可能为空）
   */
  private static parseQuotes(text: string): StockQuote[] {
    let payload: RawQuotesResponse;
    try {
      payload = JSON.parse(text) as RawQuotesResponse;
    } catch (err) {
      return [];
    }
    if (payload === null || typeof payload !== 'object') {
      return [];
    }
    const rows = payload.data;
    if (rows === undefined || !Array.isArray(rows) || rows.length === 0) {
      return [];
    }
    const result: StockQuote[] = [];
    for (let i = 0; i < rows.length; i++) {
      const q = MarketApiService.buildQuote(rows[i]);
      if (q !== null) {
        result.push(q);
      }
    }
    return result;
  }

  /**
   * 单条行情转换（接受任意代码，指数标记按 INDEXES 判定）。
   * 数值字段容错：缺失或非法时回退到当前价，保证行情对象始终可用。
   *
   * @param row 服务器单条行情原始数据
   * @returns 转换后的 StockQuote（fromServer 为 true）；symbol 或价格非法时返回 null
   */
  private static buildQuote(row: RawQuoteRow): StockQuote | null {
    const symbol = row.symbol;
    if (typeof symbol !== 'string' || symbol.length === 0) {
      return null;
    }
    const appCode = MarketApiService.fromServerSymbol(symbol);
    const price = MarketApiService.toNumber(row.price);
    if (!MarketApiService.isValid(price) || price <= 0) {
      return null;
    }
    const q = new StockQuote();
    q.stockCode = appCode;
    q.stockName = typeof row.name === 'string' && row.name.length > 0 ? row.name : appCode;
    q.isIndex = StockUniverse.isIndexCode(appCode);
    q.currentPrice = price;
    const open = MarketApiService.toNumber(row.open);
    q.openPrice = MarketApiService.isValid(open) && open > 0 ? open : price;
    const high = MarketApiService.toNumber(row.high);
    q.highPrice = MarketApiService.isValid(high) && high > 0 ? high : price;
    const low = MarketApiService.toNumber(row.low);
    q.lowPrice = MarketApiService.isValid(low) && low > 0 ? low : price;
    const prevClose = MarketApiService.toNumber(row.prev_close);
    q.preClosePrice = MarketApiService.isValid(prevClose) && prevClose > 0 ? prevClose : price;
    const lots = MarketApiService.toNumber(row.volume_lots);
    q.volume = MarketApiService.isValid(lots) && lots > 0 ? lots : 0;          // 服务器已是手
    const amount10k = MarketApiService.toNumber(row.amount_10k);
    q.turnover = MarketApiService.isValid(amount10k) && amount10k > 0 ? amount10k * 10000 : 0;  // 万元->元
    const pct = MarketApiService.toNumber(row.change_pct);
    q.changePercent = MarketApiService.isValid(pct) ? pct : q.calcChangePercent();
    q.timestamp = MarketApiService.parseTimestamp(row.timestamp);
    q.fromServer = true;
    return q;
  }

  /**
   * 解析 /kline 响应为KLineData列表；无效响应返回空数组。
   * 仅接受 OHLC 全部有效的行，成交量/成交额缺失时置 0。
   *
   * @param text 服务器响应文本（JSON）
   * @returns KLineData 列表（按服务器返回顺序，通常为时间升序）
   */
  private static parseKLines(text: string): KLineData[] {
    let payload: RawKLineResponse;
    try {
      payload = JSON.parse(text) as RawKLineResponse;
    } catch (err) {
      return [];
    }
    if (payload === null || typeof payload !== 'object') {
      return [];
    }
    const rows = payload.data;
    if (rows === undefined || !Array.isArray(rows) || rows.length === 0) {
      return [];
    }
    const result: KLineData[] = [];
    for (let i = 0; i < rows.length; i++) {
      const row = rows[i];
      const date = row.date;
      if (typeof date !== 'string' || date.length === 0) {
        continue;
      }
      const open = MarketApiService.toNumber(row.open);
      const high = MarketApiService.toNumber(row.high);
      const low = MarketApiService.toNumber(row.low);
      const close = MarketApiService.toNumber(row.close);
      if (!MarketApiService.isValid(open) || !MarketApiService.isValid(high) ||
        !MarketApiService.isValid(low) || !MarketApiService.isValid(close)) {
        continue;
      }
      const k = new KLineData();
      k.date = date;
      k.open = open;
      k.high = high;
      k.low = low;
      k.close = close;
      const lots = MarketApiService.toNumber(row.volume_lots);
      k.volume = MarketApiService.isValid(lots) && lots > 0 ? lots : 0;        // 服务器已是手
      const amount = MarketApiService.toNumber(row.amount);
      k.amount = MarketApiService.isValid(amount) && amount > 0 ? amount : 0;  // 元
      result.push(k);
    }
    return result;
  }

  /**
   * 解析服务器时间戳："20261127161457" -> 毫秒时间戳；解析失败返回当前时间。
   * 逐段校验年月日时分秒的合法范围，任一字段非法即回退 Date.now()。
   *
   * @param ts 服务器 14 位时间戳字符串（yyyyMMddHHmmss）
   * @returns 本地时区毫秒时间戳
   */
  private static parseTimestamp(ts: string | undefined): number {
    if (typeof ts === 'string' && ts.length >= 14) {
      const y = Number.parseInt(ts.substring(0, 4));
      const mo = Number.parseInt(ts.substring(4, 6));
      const d = Number.parseInt(ts.substring(6, 8));
      const h = Number.parseInt(ts.substring(8, 10));
      const mi = Number.parseInt(ts.substring(10, 12));
      const s = Number.parseInt(ts.substring(12, 14));
      if (y >= 2000 && mo >= 1 && mo <= 12 && d >= 1 && d <= 31 &&
        h >= 0 && h <= 23 && mi >= 0 && mi <= 59 && s >= 0 && s <= 59) {
        return new Date(y, mo - 1, d, h, mi, s).getTime();
      }
    }
    return Date.now();
  }

  /**
   * 宽松数值转换：number 原样返回，字符串尝试 parseFloat，其余返回 NaN。
   * 服务器 JSON 中数值字段可能以 number 或字符串两种形态出现。
   *
   * @param v 待转换的原始值
   * @returns 数值；无法转换时返回 NaN
   */
  private static toNumber(v: number | string | undefined): number {
    if (typeof v === 'number') {
      return v;
    }
    if (typeof v === 'string' && v.length > 0) {
      return Number.parseFloat(v);
    }
    return Number.NaN;
  }

  /**
   * 数值有效性校验（仅排除 NaN）。
   *
   * @param n 待校验数值
   * @returns 非 NaN 返回 true
   */
  private static isValid(n: number): boolean {
    return n === n;
  }
}
