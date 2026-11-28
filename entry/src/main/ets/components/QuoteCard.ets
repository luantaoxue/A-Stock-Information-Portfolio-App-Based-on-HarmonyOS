/**
 * @file QuoteCard.ets
 * @description 自选股行卡片组件。展示单只股票/指数的名称、代码、
 * 现价、相对前收盘的涨跌额与涨跌幅色块；涨跌方向以红涨绿跌着色，
 * 涨跌幅附带浅色背景块以增强视觉对比。整行可点击（回调由父组件注入）。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { StockQuote } from '../model/StockQuote';
import { FormatUtil } from '../utils/FormatUtil';

/**
 * 自选股行卡片：名称/代码 + 现价/涨跌额 + 涨跌幅色块。
 * 布局三段式：左列（名称+代码，弹性占宽）、中列（现价+涨跌额，
 * 右对齐）、右侧涨跌幅色块（固定宽 78px）。
 * 颜色规则：涨跌幅 >0 红色、<0 绿色、=0 灰色，色块背景为对应浅色。
 */
@Component
export struct QuoteCard {
  /** 行情数据（父组件单向同步） */
  @Prop quote: StockQuote = new StockQuote();
  /** 整行点击回调（父组件注入，通常用于跳转K线页） */
  onCardClick: () => void = () => {};

  /**
   * 相对前收盘的涨跌额（现价 - 前收盘）。
   * 注意：@Prop 深拷贝后实例方法会丢失，这里只读字段。
   *
   * @returns 涨跌额（元）
   */
  private changeAmount(): number {
    return this.quote.currentPrice - this.quote.preClosePrice;
  }

  /**
   * 涨跌方向文本色：涨红、跌绿、平灰。
   *
   * @returns 十六进制颜色字符串
   */
  private priceColor(): string {
    if (this.quote.changePercent > 0) {
      return '#E64340';
    }
    if (this.quote.changePercent < 0) {
      return '#0A9C56';
    }
    return '#666666';
  }

  /**
   * 涨跌幅色块背景色：涨浅红、跌浅绿、平浅灰。
   *
   * @returns 十六进制颜色字符串
   */
  private priceBgColor(): string {
    if (this.quote.changePercent > 0) {
      return '#FDECEA';
    }
    if (this.quote.changePercent < 0) {
      return '#E6F7EF';
    }
    return '#F2F2F2';
  }

  /**
   * 行卡片布局：白底圆角行容器，三段式横向排列。
   */
  build() {
    Row() {
      // 左列：名称 + 代码（名称超长省略号截断）
      Column() {
        Text(this.quote.stockName)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#222222')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.quote.stockCode)
          .fontSize(11)
          .fontColor('#999999')
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      // 中列：现价 + 涨跌额（右对齐，方向着色）
      Column() {
        Text(this.quote.currentPrice.toFixed(2))
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.priceColor())
        Text(FormatUtil.signed(this.changeAmount(), 2))
          .fontSize(11)
          .fontColor(this.priceColor())
          .margin({ top: 2 })
      }
      .alignItems(HorizontalAlign.End)

      // 右侧：涨跌幅色块（浅色背景 + 方向着色文本）
      Text(FormatUtil.signedPercent(this.quote.changePercent))
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.priceColor())
        .width(78)
        .height(32)
        .textAlign(TextAlign.Center)
        .backgroundColor(this.priceBgColor())
        .borderRadius(4)
        .margin({ left: 10 })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
    .borderRadius(8)
    .backgroundColor(Color.White)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onCardClick();
    })
  }
}
