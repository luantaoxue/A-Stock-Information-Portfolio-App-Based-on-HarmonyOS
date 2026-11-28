/**
 * @file StockWidgetCard.ets
 * @description 单只股票桌面卡片（支持 2x2 / 2x4 两种尺寸）。
 * 数据由 WidgetService.buildCardData 经 LocalStorage 键
 * wName/wCode/wPrice/wChange/wChangeAmount/updateTime/dimension
 * 注入；点击卡片通过 postCardAction router 拉起 EntryAbility
 * 并携带 stockCode 跳转该股 K 线页。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

/**
 * 单只股票卡片（2x2 / 2x4）：名称/代码/现价/涨跌幅/涨跌额展示。
 */
let stockCardStorage = new LocalStorage();

/**
 * 单只股票卡片：2x2 紧凑纵向布局、2x4 横向布局。
 * 涨跌文本以 +/- 前缀判定红涨绿跌着色。
 */
@Entry(stockCardStorage)
@Component
struct StockWidgetCard {
  /** 股票名称 */
  @LocalStorageProp('wName') wName: string = '招商银行';
  /** 股票代码 */
  @LocalStorageProp('wCode') wCode: string = '600036.SH';
  /** 现价文本 */
  @LocalStorageProp('wPrice') wPrice: string = '--';
  /** 涨跌幅文本（如 '+1.25%'） */
  @LocalStorageProp('wChange') wChange: string = '--';
  /** 涨跌额文本（如 '+0.55'） */
  @LocalStorageProp('wChangeAmount') wChangeAmount: string = '--';
  /** 更新时间文本 */
  @LocalStorageProp('updateTime') updateTime: string = '';
  /** 卡片尺寸（'2*2' / '2*4'） */
  @LocalStorageProp('dimension') dimension: string = '2*2';

  /**
   * 涨跌着色：'-' 前缀绿、'+' 前缀红、其余灰。
   *
   * @param text 涨跌文本
   * @returns 十六进制颜色字符串
   */
  private changeColor(text: string): string {
    if (text.indexOf('-') === 0) {
      return '#0A9C56';
    }
    if (text.indexOf('+') === 0) {
      return '#E64340';
    }
    return '#666666';
  }

  /**
   * 2x2：紧凑纵向布局（名称+时间 → 代码 → 大字现价 → 涨跌）。
   */
  @Builder squareLayout() {
    Column() {
      // 名称行 + 更新时间
      Row() {
        Text(this.wName)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor('#222222')
          .maxLines(1)
        Blank()
        Text(this.updateTime)
          .fontSize(9)
          .fontColor('#AAAAAA')
      }
      .width('100%')

      Text(this.wCode)
        .fontSize(10)
        .fontColor('#999999')
        .margin({ top: 2 })

      Blank()

      // 现价大字（随涨跌着色）
      Text(this.wPrice)
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.changeColor(this.wChange))

      // 涨跌幅 + 涨跌额
      Text(this.wChange + '  ' + this.wChangeAmount)
        .fontSize(12)
        .fontColor(this.changeColor(this.wChange))
        .margin({ top: 2 })
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
  }

  /**
   * 2x4：横向布局，左侧名称/代码/更新时间、右侧大字报价。
   */
  @Builder wideLayout() {
    Row() {
      // 左：股票信息
      Column() {
        Text(this.wName)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#222222')
          .maxLines(1)
        Text(this.wCode)
          .fontSize(11)
          .fontColor('#999999')
          .margin({ top: 3 })
        Blank()
        Text(this.updateTime)
          .fontSize(9)
          .fontColor('#AAAAAA')
      }
      .layoutWeight(1)
      .height('100%')
      .alignItems(HorizontalAlign.Start)

      // 右：现价与涨跌（右对齐）
      Column() {
        Blank()
        Text(this.wPrice)
          .fontSize(34)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.changeColor(this.wChange))
        Text(this.wChange + '  ' + this.wChangeAmount)
          .fontSize(13)
          .fontColor(this.changeColor(this.wChange))
          .margin({ top: 4 })
      }
      .height('100%')
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .height('100%')
  }

  /**
   * 卡片骨架：按 dimension 选择布局；整卡点击经
   * postCardAction router 拉起 EntryAbility 并携带 stockCode，
   * 由 EntryAbility 写入 AppStorage 'pendingStockCode' 完成
   * 冷/热启动跳转到对应 K 线页。
   */
  build() {
    Column() {
      if (this.dimension === '2*4') {
        this.wideLayout()
      } else {
        this.squareLayout()
      }
    }
    .padding(12)
    .width('100%')
    .height('100%')
    .backgroundColor(Color.White)
    .onClick(() => {
      postCardAction(this, {
        'action': 'router',
        'abilityName': 'EntryAbility',
        'params': {
          'stockCode': this.wCode
        }
      });
    })
  }
}
