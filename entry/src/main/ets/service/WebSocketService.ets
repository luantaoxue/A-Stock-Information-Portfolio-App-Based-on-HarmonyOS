/**
 * @file WebSocketService.ets
 * @description 行情长连接推送服务（单例，预留通道）。
 * 尝试通过 WebSocket 长连接接收实时行情推送，失败按指数退避自动重连
 * （最多 3 次：1s/2s/4s），无可用服务端时由 MockDataService 兜底。
 * 当前主数据链路为 QuoteService 的 HTTP 轮询，本服务保留为接入
 * 实时推送服务端时的即插通道。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { webSocket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { StockQuote } from '../model/StockQuote';
import { StockUniverse } from '../model/StockUniverse';

/** 订阅请求消息体：连接建立后发送给服务端声明关注的代码集合 */
interface SubscribeMessage {
  type: string;
  codes: string[];
}

/** 服务端推送的单条行情原始结构 */
interface RawQuoteItem {
  stockCode?: string;
  stockName?: string;
  price?: number;
  open?: number;
  high?: number;
  low?: number;
  preClose?: number;
  volume?: number;
}

/** 服务端推送消息原始结构 */
interface RawQuoteMessage {
  type?: string;
  data?: RawQuoteItem[];
}

/**
 * 行情推送服务：尝试长连接接收实时数据，失败自动退避重连（最多3次），
 * 无服务端时由 MockDataService 兜底。
 *
 * 使用方式：
 * ```ts
 * WebSocketService.getInstance().setListener((quotes) => { ... });
 * WebSocketService.getInstance().connect();
 * ```
 */
export class WebSocketService {
  private static instance: WebSocketService | null = null;
  private static readonly MAX_RECONNECT: number = 3;                          // 最大重连次数
  private static readonly WS_URL: string = 'wss://echo.websocket.events';    // 服务端地址
  private static readonly DOMAIN: number = 0x0201;                           // hilog 日志域
  private ws: webSocket.WebSocket | null = null;             // 当前连接实例
  private listener: ((quotes: StockQuote[]) => void) | null = null; // 实时数据回调
  private reconnectAttempts: number = 0;                     // 已重连次数
  private closedByUser: boolean = false;                     // 用户主动关闭标志（关闭后不再重连）
  private reconnectTimer: number = -1;                       // 重连定时器句柄

  /**
   * 获取单例。
   *
   * @returns WebSocketService 全局唯一实例
   */
  static getInstance(): WebSocketService {
    if (WebSocketService.instance === null) {
      WebSocketService.instance = new WebSocketService();
    }
    return WebSocketService.instance;
  }

  /**
   * 设置实时数据回调（服务端推送解析成功后以 StockQuote 列表回调）。
   *
   * @param listener 行情回调（传 null 可解除）
   */
  setListener(listener: (quotes: StockQuote[]) => void): void {
    this.listener = listener;
  }

  /**
   * 建立连接（幂等：已有存活连接时直接返回）。
   * 连接成功后自动发送内置全集的订阅请求；连接关闭或建立失败时
   * 自动调度指数退避重连。
   */
  connect(): void {
    if (this.ws !== null) {
      return;
    }
    this.closedByUser = false;
    const ws = webSocket.createWebSocket();
    this.ws = ws;
    ws.on('open', (err: BusinessError, value: Object) => {
      // 连接建立：重置重连计数并订阅全部内置代码
      this.reconnectAttempts = 0;
      hilog.info(WebSocketService.DOMAIN, 'WsService', 'websocket connected');
      this.sendSubscription(ws);
    });
    ws.on('message', (err: BusinessError, value: string | ArrayBuffer) => {
      this.handleMessage(value);
    });
    ws.on('close', (err: BusinessError, value: webSocket.CloseResult) => {
      hilog.info(WebSocketService.DOMAIN, 'WsService', 'websocket closed');
      this.teardown(ws);
      this.scheduleReconnect();
    });
    ws.on('error', (err: BusinessError) => {
      hilog.error(WebSocketService.DOMAIN, 'WsService', 'websocket error: %{public}s', err.message);
    });
    ws.connect(WebSocketService.WS_URL, (err: BusinessError, value: boolean) => {
      if (err) {
        // 建连失败：清理并进入退避重连流程
        hilog.error(WebSocketService.DOMAIN, 'WsService', 'connect failed: %{public}s', err.message);
        this.teardown(ws);
        this.scheduleReconnect();
      }
    });
  }

  /**
   * 主动关闭（不再重连）。
   * 清除未决的重连定时器并拆除当前连接；之后如需恢复须重新调用 connect()。
   */
  close(): void {
    this.closedByUser = true;
    if (this.reconnectTimer >= 0) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
    const ws = this.ws;
    if (ws !== null) {
      this.teardown(ws);
    }
  }

  /**
   * 拆除指定连接：注销全部事件回调并关闭底层 socket。
   * 仅当传入实例仍是当前连接时才清空 this.ws，避免竞态误清新连接。
   *
   * @param ws 待拆除的连接实例
   */
  private teardown(ws: webSocket.WebSocket): void {
    try {
      ws.off('open');
      ws.off('message');
      ws.off('close');
      ws.off('error');
      ws.close().catch(() => {
      });
    } catch (err) {
      // 忽略关闭异常
    }
    if (this.ws === ws) {
      this.ws = null;
    }
  }

  /**
   * 调度指数退避重连（1s、2s、4s...），达到上限后放弃。
   * 用户主动关闭（closedByUser）时不再重连。
   */
  private scheduleReconnect(): void {
    if (this.closedByUser) {
      return;
    }
    if (this.reconnectAttempts >= WebSocketService.MAX_RECONNECT) {
      hilog.info(WebSocketService.DOMAIN, 'WsService', 'reconnect attempts exhausted');
      return;
    }
    // 指数退避：第 n 次重连延迟 2^n 秒
    const delay = 1000 * Math.pow(2, this.reconnectAttempts);
    this.reconnectAttempts++;
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      this.connect();
    }, delay);
  }

  /**
   * 连接建立后发送订阅请求：订阅 StockUniverse.ALL 全部内置代码。
   *
   * @param ws 已建立的连接实例
   */
  private sendSubscription(ws: webSocket.WebSocket): void {
    const codes: string[] = [];
    for (let i = 0; i < StockUniverse.ALL.length; i++) {
      codes.push(StockUniverse.ALL[i].code);
    }
    const msg: SubscribeMessage = { type: 'subscribe', codes: codes };
    ws.send(JSON.stringify(msg)).catch(() => {
    });
  }

  /**
   * 处理收到的消息：文本直接透传，二进制先按 UTF-8 解码再解析。
   *
   * @param value 消息内容（字符串或 ArrayBuffer）
   */
  private handleMessage(value: string | ArrayBuffer): void {
    let text: string;
    if (typeof value === 'string') {
      text = value;
    } else {
      const decoder = util.TextDecoder.create('utf-8');
      text = decoder.decodeToString(new Uint8Array(value));
    }
    this.dispatchQuotes(text);
  }

  /**
   * 解析服务端推送：{"type":"quotes","data":[{...}]}。
   * 逐条校验代码与价格有效性，缺失字段回退到当前价；解析成功且回调
   * 存在时以 StockQuote 列表触发回调。非法消息一律静默忽略。
   *
   * @param text 服务端消息文本
   */
  private dispatchQuotes(text: string): void {
    let payload: RawQuoteMessage;
    try {
      payload = JSON.parse(text) as RawQuoteMessage;
    } catch (err) {
      return;
    }
    if (payload === null || typeof payload !== 'object') {
      return;
    }
    if (payload.type !== 'quotes') {
      return;
    }
    const items = payload.data;
    if (items === undefined || !Array.isArray(items)) {
      return;
    }
    const quotes: StockQuote[] = [];
    for (let i = 0; i < items.length; i++) {
      const it = items[i];
      const code = it.stockCode;
      // 代码与价格是硬性字段，缺失或非法即丢弃该条
      if (typeof code !== 'string' || code.length === 0) {
        continue;
      }
      const price = it.price;
      if (typeof price !== 'number' || price <= 0) {
        continue;
      }
      const q = new StockQuote();
      q.stockCode = code;
      q.stockName = typeof it.stockName === 'string' ? it.stockName : code;
      q.currentPrice = price;
      // 其余字段缺失时回退到当前价，保证行情对象数值自洽
      q.openPrice = typeof it.open === 'number' ? it.open : price;
      q.highPrice = typeof it.high === 'number' ? it.high : price;
      q.lowPrice = typeof it.low === 'number' ? it.low : price;
      q.preClosePrice = typeof it.preClose === 'number' ? it.preClose : price;
      q.volume = typeof it.volume === 'number' ? it.volume : 0;
      q.changePercent = q.calcChangePercent();
      q.timestamp = Date.now();
      quotes.push(q);
    }
    if (quotes.length > 0 && this.listener !== null) {
      this.listener(quotes);
    }
  }
}
