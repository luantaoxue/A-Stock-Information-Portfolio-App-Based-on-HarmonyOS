/**
 * @file KLineData.ets
 * @description K线数据模型与周期枚举定义，是 K 线图（KLineChart）与服务端
 * K线接口（MarketApiService / MockDataService）之间的统一数据结构。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

/**
 * K线数据点（日/周/月级）。
 *
 * 描述某一周期内的一根蜡烛：开盘价、最高价、最低价、收盘价（OHLC）
 * 及成交量、成交额。阳线（close >= open）与阴线（close < open）由
 * 绘制层根据数值关系自行判断。
 *
 * @example
 * ```ts
 * const k = new KLineData();
 * k.date = '2026-11-27';
 * k.open = 38.20;
 * k.close = 38.56;  // 收盘高于开盘，为阳线
 * k.high = 38.80;
 * k.low = 38.10;
 * ```
 */
export class KLineData {
  date: string = '';   // 日期（如 2026-11-27；周/月K取该周期首日的日期字符串）
  open: number = 0;    // 开盘价
  high: number = 0;    // 最高价
  low: number = 0;     // 最低价
  close: number = 0;   // 收盘价
  volume: number = 0;  // 成交量（手）
  amount: number = 0;  // 成交额（元）

  /**
   * 深拷贝当前 K 线数据点。
   *
   * @returns 与当前实例字段完全一致的新 KLineData 实例
   */
  copy(): KLineData {
    const d = new KLineData();
    d.date = this.date;
    d.open = this.open;
    d.high = this.high;
    d.low = this.low;
    d.close = this.close;
    d.volume = this.volume;
    d.amount = this.amount;
    return d;
  }
}

/**
 * K线周期枚举。
 * 用于 K 线页周期切换（日K/周K/月K）以及服务端 /kline 接口的 period 参数映射。
 */
export enum KLinePeriod {
  DAILY = 0,    // 日K
  WEEKLY = 1,   // 周K（由日K聚合或服务端直接提供）
  MONTHLY = 2   // 月K（由日K聚合或服务端直接提供）
}
