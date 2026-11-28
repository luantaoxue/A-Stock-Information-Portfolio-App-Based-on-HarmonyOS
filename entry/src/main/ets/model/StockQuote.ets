/**
 * @file StockQuote.ets
 * @description 实时行情数据模型，是整个应用行情链路的核心载体。
 * 服务器行情（MarketApiService）、模拟行情（MockDataService）、桌面卡片数据
 * （WidgetService）与各页面展示均以本类实例为统一数据结构。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

/**
 * 单条行情数据（实时报价）。
 *
 * 该类描述某只股票或指数在某一时刻的完整报价快照，包含价格、成交量、
 * 涨跌幅等字段。数据可能来源于本地行情服务器（fromServer 为 true）或
 * 确定性模拟数据源（fromServer 为 false）。
 *
 * @example
 * ```ts
 * const quote = new StockQuote();
 * quote.stockCode = '600036.SH';
 * quote.stockName = '招商银行';
 * quote.currentPrice = 38.56;
 * quote.preClosePrice = 38.20;
 * quote.changePercent = quote.calcChangePercent(); // 0.94
 * ```
 */
export class StockQuote {
  stockCode: string = '';       // 股票代码（如 600036.SH，格式为"代码.市场"）
  stockName: string = '';       // 股票名称（如 招商银行）
  isIndex: boolean = false;     // 是否为指数（指数不参与自选/分组等股票类操作展示逻辑）
  currentPrice: number = 0;     // 当前价（最新成交价）
  openPrice: number = 0;        // 开盘价
  highPrice: number = 0;        // 最高价
  lowPrice: number = 0;         // 最低价
  preClosePrice: number = 0;    // 昨收价（计算涨跌幅的基准）
  volume: number = 0;           // 成交量（手）
  turnover: number = 0;         // 成交额（元）
  changePercent: number = 0;    // 涨跌幅（%，正为涨、负为跌）
  timestamp: number = 0;        // 行情时间戳（毫秒）
  fromServer: boolean = false;  // 是否来自本地服务器实时接口（false 表示模拟数据）

  /**
   * 计算涨跌幅（%）。
   * 涨跌幅 = (当前价 - 昨收价) / 昨收价 * 100。
   *
   * @returns 涨跌幅百分比值；昨收价为 0（数据缺失）时返回 0，避免除零
   */
  calcChangePercent(): number {
    if (this.preClosePrice === 0) {
      return 0;
    }
    return ((this.currentPrice - this.preClosePrice) / this.preClosePrice) * 100;
  }

  /**
   * 计算涨跌额。
   * 涨跌额 = 当前价 - 昨收价。
   *
   * @returns 涨跌额（元，正为涨、负为跌）
   */
  calcChangeAmount(): number {
    return this.currentPrice - this.preClosePrice;
  }

  /**
   * 深拷贝当前行情对象。
   * 用于服务层对外提供快照时隔离内部状态，防止外部修改影响缓存数据。
   *
   * @returns 与当前实例字段完全一致的新 StockQuote 实例
   */
  copy(): StockQuote {
    const q = new StockQuote();
    q.stockCode = this.stockCode;
    q.stockName = this.stockName;
    q.isIndex = this.isIndex;
    q.currentPrice = this.currentPrice;
    q.openPrice = this.openPrice;
    q.highPrice = this.highPrice;
    q.lowPrice = this.lowPrice;
    q.preClosePrice = this.preClosePrice;
    q.volume = this.volume;
    q.turnover = this.turnover;
    q.changePercent = this.changePercent;
    q.timestamp = this.timestamp;
    q.fromServer = this.fromServer;
    return q;
  }
}
