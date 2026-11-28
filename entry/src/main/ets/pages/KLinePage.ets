/**
 * @file KLinePage.ets
 * @description K线详情页（@Entry）。实时报价头部（现价/涨跌幅/涨跌额/
 * 今开/最高/最低/昨收）+ 日/周/月K线蜡烛图（十字光标）+ 加自选/
 * 设置提醒操作。K线采用"模拟数据即时渲染 → 服务器数据异步替换"
 * 的双层加载策略，实时行情通过 syncLastCandle 同步到最后一根K线。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { StockQuote } from '../model/StockQuote';
import { KLineData, KLinePeriod } from '../model/KLineData';
import { GroupService } from '../service/GroupService';
import { QuoteService } from '../service/QuoteService';
import { MockDataService } from '../service/MockDataService';
import { MarketApiService } from '../service/MarketApiService';
import { StockDirectoryService } from '../service/StockDirectoryService';
import { KLineChart } from '../components/KLineChart';
import { FormatUtil } from '../utils/FormatUtil';
import { AlertRuleEditParams } from './AlertRuleEditPage';

/**
 * K线页路由参数：目标股票/指数代码。
 */
export class KLinePageParams {
  readonly stockCode: string;

  /**
   * @param stockCode 股票/指数代码
   */
  constructor(stockCode: string) {
    this.stockCode = stockCode;
  }
}

/**
 * K线页：实时报价头部 + 日/周/月K蜡烛图（十字光标）+ 加自选/设置提醒。
 *
 * 数据流：registerFocus 将代码纳入 QuoteService 轮询集合，行情回调
 * 更新头部并同步最后一根K线；切周期时 reloadKLines 以模拟数据即时
 * 渲染，再以服务器数据整体替换（klineSeq 守卫丢弃过期异步响应）。
 */
@Entry
@Component
struct KLinePage {
  /** 当前股票/指数代码 */
  @State stockCode: string = '';
  /** 当前证券名称（优先目录名，行情刷新后以行情名为准） */
  @State stockName: string = '';
  /** 当前实时行情 */
  @State quote: StockQuote = new StockQuote();
  /** K线周期（日/周/月） */
  @State period: KLinePeriod = KLinePeriod.DAILY;
  /** K线数据（模拟先行 + 服务器替换） */
  @State kLines: KLineData[] = [];
  /** 是否已自选（任一分组） */
  @State isWatched: boolean = false;
  // K线异步加载守卫：切周期/退出页面时自增，丢弃过期响应
  private klineSeq: number = 0;
  // 当前K线数据是否来自服务器（与行情来源不一致时跳过最后一根同步）
  private klinesFromServer: boolean = false;
  /** 行情刷新回调（QuoteService 通知入口） */
  private quoteListener = (quotes: StockQuote[]): void => {
    this.onQuotes(quotes);
  };

  /**
   * 页面挂载：解析路由参数（缺省回退 '600036.SH'），初始化名称、
   * 行情、自选态与K线，并将代码注册为轮询焦点（任意代码立即进入
   * 轮询集合）。
   */
  aboutToAppear(): void {
    let code = '';
    const params = this.getUIContext().getRouter().getParams() as KLinePageParams;
    // 参数校验：仅接受非空字符串代码
    if (params !== undefined && params !== null && typeof params.stockCode === 'string' && params.stockCode.length > 0) {
      code = params.stockCode;
    }
    if (code.length === 0) {
      code = '600036.SH'; // 缺省回退：招商银行
    }
    this.stockCode = code;
    // 名称优先取目录（覆盖未知代码的场景），行情到达后被行情名覆盖
    const dirName = StockDirectoryService.getInstance().nameOf(code);
    this.stockName = dirName.length > 0 ? dirName : code;
    this.quote = this.fetchQuote(code);
    this.isWatched = GroupService.getInstance().isWatched(code);
    this.reloadKLines();
    // 注册轮询焦点：任意代码立即进入轮询集合
    QuoteService.getInstance().registerFocus(code);
    QuoteService.getInstance().addListener(this.quoteListener);
  }

  /**
   * 页面卸载：自增序列号使在途异步失效，清理轮询焦点与行情订阅。
   */
  aboutToDisappear(): void {
    this.klineSeq++;
    QuoteService.getInstance().clearFocus(this.stockCode);
    QuoteService.getInstance().removeListener(this.quoteListener);
  }

  /**
   * 页面重新显示（从选股/编辑页返回）：刷新自选态。
   */
  onPageShow(): void {
    this.isWatched = GroupService.getInstance().isWatched(this.stockCode);
  }

  /**
   * 查询单只行情快照（无数据返回空对象保证渲染安全）。
   *
   * @param code 股票代码
   * @returns 行情对象（可能为空行情）
   */
  private fetchQuote(code: string): StockQuote {
    const q = QuoteService.getInstance().getQuote(code);
    if (q !== null) {
      return q;
    }
    return new StockQuote();
  }

  /**
   * 行情刷新处理：命中当前代码则更新头部行情与名称，
   * 并将实时价同步到最后一根K线。
   *
   * @param quotes QuoteService 推送的最新一批行情
   */
  private onQuotes(quotes: StockQuote[]): void {
    for (let i = 0; i < quotes.length; i++) {
      if (quotes[i].stockCode === this.stockCode) {
        this.quote = quotes[i];
        // 行情携带的有效名称覆盖本地缓存名（目录名可能是代码回退值）
        if (quotes[i].stockName.length > 0 && quotes[i].stockName !== this.stockName) {
          this.stockName = quotes[i].stockName;
        }
        this.syncLastCandle(quotes[i]);
        return;
      }
    }
  }

  /**
   * 实时价同步到最后一根K线；行情与K线数据源不一致时跳过，避免跳变伪影。
   * 收盘价直接覆盖，最高/低价只做扩张（只允许创新高/新低）；
   * 数据变化后以 slice 拷贝触发 @State 引用更新。
   *
   * @param q 最新行情
   */
  private syncLastCandle(q: StockQuote): void {
    // 数据源一致性守卫：行情与K线必须同为服务器来源或同为模拟来源
    if (this.kLines.length === 0 || q.fromServer !== this.klinesFromServer) {
      return;
    }
    const last = this.kLines[this.kLines.length - 1];
    // 无变化时跳过，减少无效刷新
    if (last.close === q.currentPrice && last.high === q.highPrice && last.low === q.lowPrice) {
      return;
    }
    last.close = q.currentPrice;
    if (q.highPrice > last.high) {
      last.high = q.highPrice;
    }
    if (q.lowPrice < last.low) {
      last.low = q.lowPrice;
    }
    // 浅拷贝数组触发 @State 状态更新与图表重绘
    this.kLines = this.kLines.slice(0);
  }

  /**
   * 重新加载K线：先用模拟数据即时渲染（避免等待网络），再异步拉取
   * 服务器K线整体替换；klineSeq 序列号守卫丢弃切周期/退出后的过期响应。
   * 拉取数量按周期递减：日 250 / 周 120 / 月 60。
   */
  private reloadKLines(): void {
    const seq = ++this.klineSeq;
    const code = this.stockCode;
    const period = this.period;
    const count = period === KLinePeriod.DAILY ? 250 : (period === KLinePeriod.WEEKLY ? 120 : 60);
    // 先用模拟数据即时渲染，避免等待网络
    this.klinesFromServer = false;
    if (period === KLinePeriod.WEEKLY) {
      this.kLines = MockDataService.getWeeklyKLines(code, 60);
    } else if (period === KLinePeriod.MONTHLY) {
      this.kLines = MockDataService.getMonthlyKLines(code, 60);
    } else {
      this.kLines = MockDataService.getDailyKLines(code, 120);
    }
    // 再异步拉服务器K线，成功后整体替换（seq守卫丢弃过期响应）
    MarketApiService.fetchKLines(code, period, count).then((rows: KLineData[]) => {
      // 过期响应（已切周期/退出页面）或空数据：丢弃
      if (seq !== this.klineSeq || rows.length === 0) {
        return;
      }
      this.kLines = rows;
      this.klinesFromServer = true;
    }).catch(() => {
      // 服务器失败：保持模拟数据展示
    });
  }

  /**
   * 切换K线周期（重复选择忽略）并重新加载。
   *
   * @param p 目标周期
   */
  private selectPeriod(p: KLinePeriod): void {
    if (this.period === p) {
      return;
    }
    this.period = p;
    this.reloadKLines();
  }

  /**
   * 涨跌方向文本色：涨红、跌绿、平灰。
   *
   * @returns 十六进制颜色字符串
   */
  private changeColor(): string {
    if (this.quote.changePercent > 0) {
      return '#E64340';
    }
    if (this.quote.changePercent < 0) {
      return '#0A9C56';
    }
    return '#666666';
  }

  /**
   * 周期切换文本色（选中主题蓝，未选中灰）。
   *
   * @param p 周期
   * @returns 十六进制颜色字符串
   */
  private periodColor(p: KLinePeriod): string {
    return this.period === p ? '#2A5CAA' : '#888888';
  }

  /**
   * 周期切换背景色（选中浅蓝，未选中白）。
   *
   * @param p 周期
   * @returns 十六进制颜色字符串
   */
  private periodBg(p: KLinePeriod): string {
    return this.period === p ? '#EBF0FA' : '#FFFFFF';
  }

  /**
   * 自选按钮文案（已自选/加自选）。
   *
   * @returns 按钮文本
   */
  private watchButtonText(): string {
    return this.isWatched ? '已自选' : '加自选';
  }

  /**
   * 自选按钮背景色（已自选灰、未自选主题蓝）。
   *
   * @returns 十六进制颜色字符串
   */
  private watchButtonColor(): string {
    return this.isWatched ? '#BFBFBF' : '#2A5CAA';
  }

  /**
   * 返回上一页。
   */
  private goBack(): void {
    this.getUIContext().getRouter().back();
  }

  /**
   * "加自选/已自选"按钮：未自选时直接加入自选（第一个分组），
   * 已自选时点击移除（从所有分组移除，即取消自选）。
   */
  private toggleWatch(): void {
    if (this.isWatched) {
      GroupService.getInstance().removeFromAll(this.stockCode);
      this.isWatched = false;
      return;
    }
    const groups = GroupService.getInstance().getGroups();
    if (groups.length === 0) {
      return; // 无分组时不允许加入
    }
    GroupService.getInstance().addStock(groups[0].id, this.stockCode);
    this.isWatched = true;
  }

  /**
   * 跳转设置提醒页（新建规则并预置当前代码）。
   */
  private goAlertEdit(): void {
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/AlertRuleEditPage',
      params: new AlertRuleEditParams('', this.stockCode)
    }).catch(() => {
    });
  }

  /**
   * 页面骨架：返回栏 → 报价头部 → 关键价位四列 → 周期切换 →
   * K线图 → 量额信息 → 底部操作按钮。
   */
  build() {
    Column() {
      // 顶部返回栏：返回键 + 名称/代码 + 设置提醒入口
      Row() {
        Text('<')
          .fontSize(24)
          .fontColor('#222222')
          .padding({ left: 4, right: 12, top: 6, bottom: 6 })
          .onClick(() => {
            this.goBack();
          })
        Column() {
          Text(this.stockName)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor('#222222')
          Text(this.stockCode)
            .fontSize(11)
            .fontColor('#999999')
            .margin({ top: 1 })
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        Text('设置提醒')
          .fontSize(13)
          .fontColor('#2A5CAA')
          .padding({ left: 12, right: 4, top: 6, bottom: 6 })
          .onClick(() => {
            this.goAlertEdit();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 6 })

      // 报价头部：大号现价 + 涨跌幅 + 涨跌额（方向着色）
      Row() {
        Text(this.quote.currentPrice.toFixed(2))
          .fontSize(30)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.changeColor())
        Text(FormatUtil.signedPercent(this.quote.changePercent))
          .fontSize(15)
          .fontColor(this.changeColor())
          .margin({ left: 10 })
        Text(FormatUtil.signed(this.quote.currentPrice - this.quote.preClosePrice, 2))
          .fontSize(15)
          .fontColor(this.changeColor())
          .margin({ left: 10 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8 })
      .alignItems(VerticalAlign.Bottom)

      // 关键价位四列：今开 / 最高 / 最低 / 昨收
      Row() {
        Column() {
          Text('今开')
            .fontSize(11)
            .fontColor('#999999')
          Text(this.quote.openPrice.toFixed(2))
            .fontSize(13)
            .fontColor('#333333')
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Column() {
          Text('最高')
            .fontSize(11)
            .fontColor('#999999')
          Text(this.quote.highPrice.toFixed(2))
            .fontSize(13)
            .fontColor('#E64340')
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Column() {
          Text('最低')
            .fontSize(11)
            .fontColor('#999999')
          Text(this.quote.lowPrice.toFixed(2))
            .fontSize(13)
            .fontColor('#0A9C56')
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Column() {
          Text('昨收')
            .fontSize(11)
            .fontColor('#999999')
          Text(this.quote.preClosePrice.toFixed(2))
            .fontSize(13)
            .fontColor('#333333')
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10 })

      // 周期切换：日K / 周K / 月K
      Row({ space: 8 }) {
        Text('日K')
          .fontSize(13)
          .fontColor(this.periodColor(KLinePeriod.DAILY))
          .backgroundColor(this.periodBg(KLinePeriod.DAILY))
          .padding({ left: 16, right: 16, top: 6, bottom: 6 })
          .borderRadius(14)
          .onClick(() => {
            this.selectPeriod(KLinePeriod.DAILY);
          })
        Text('周K')
          .fontSize(13)
          .fontColor(this.periodColor(KLinePeriod.WEEKLY))
          .backgroundColor(this.periodBg(KLinePeriod.WEEKLY))
          .padding({ left: 16, right: 16, top: 6, bottom: 6 })
          .borderRadius(14)
          .onClick(() => {
            this.selectPeriod(KLinePeriod.WEEKLY);
          })
        Text('月K')
          .fontSize(13)
          .fontColor(this.periodColor(KLinePeriod.MONTHLY))
          .backgroundColor(this.periodBg(KLinePeriod.MONTHLY))
          .padding({ left: 16, right: 16, top: 6, bottom: 6 })
          .borderRadius(14)
          .onClick(() => {
            this.selectPeriod(KLinePeriod.MONTHLY);
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12 })

      // K线图区（固定高度 360px）
      Column() {
        KLineChart({ kLines: this.kLines, period: this.period })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10 })
      .height(360)

      // 量额信息行
      Row() {
        Text('成交量 ' + FormatUtil.volumeText(this.quote.volume))
          .fontSize(11)
          .fontColor('#999999')
        Text('成交额 ' + FormatUtil.amountText(this.quote.turnover))
          .fontSize(11)
          .fontColor('#999999')
          .margin({ left: 14 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 6 })

      Blank()

      // 底部操作：加自选（实底）+ 设置提醒（描边）
      Row({ space: 12 }) {
        Button(this.watchButtonText())
          .layoutWeight(1)
          .height(42)
          .backgroundColor(this.watchButtonColor())
          .fontColor(Color.White)
          .fontSize(15)
          .onClick(() => {
            this.toggleWatch();
          })
        Button('设置提醒')
          .layoutWeight(1)
          .height(42)
          .backgroundColor(Color.White)
          .fontColor('#2A5CAA')
          .fontSize(15)
          .border({ width: 1, color: '#2A5CAA' })
          .onClick(() => {
            this.goAlertEdit();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 16 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }
}
