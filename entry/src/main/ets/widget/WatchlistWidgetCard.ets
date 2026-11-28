/**
 * @file WatchlistWidgetCard.ets
 * @description 自选股与指数看板桌面卡片（支持 2x2 / 2x4 / 4x4 三种
 * 尺寸）。数据由 WidgetService.buildCardData 经 LocalStorage 键
 * idx1~idx4（指数）与 s1~s6（自选股）注入；点击卡片经
 * postCardAction router 拉起 EntryAbility 进入应用主页。
 * 布局策略：2x2 仅三大指数；2x4 三大指数 + 自选前三；
 * 4x4 四大指数 + 自选前六。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

/**
 * 自选股与指数看板卡片（2x2 / 2x4 / 4x4）。
 */
let watchlistCardStorage = new LocalStorage();

/**
 * 行情行子组件：标签 + 价格 + 涨跌幅（右对齐定宽列）。
 */
@Component
struct QuoteRow {
  /** 行标签（指数/股票名称） */
  @Prop labelText: string = '';
  /** 价格文本 */
  @Prop priceText: string = '--';
  /** 涨跌幅文本 */
  @Prop changeText: string = '--';
  /** 字号 */
  @Prop rowFont: number = 11;
  /** 涨跌列宽度 */
  @Prop changeColWidth: number = 58;
  /** 行上边距 */
  @Prop rowMarginTop: number = 4;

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
   * 行骨架：标签弹性占位 → 价格 → 涨跌幅（定宽右对齐）。
   */
  build() {
    Row() {
      Text(this.labelText)
        .fontSize(this.rowFont)
        .fontColor('#444444')
        .layoutWeight(1)
        .maxLines(1)
      Text(this.priceText)
        .fontSize(this.rowFont)
        .fontColor('#333333')
        .margin({ left: 4 })
      Text(this.changeText)
        .fontSize(this.rowFont)
        .fontColor(this.changeColor(this.changeText))
        .width(this.changeColWidth)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .margin({ top: this.rowMarginTop })
  }
}

/**
 * 自选看板卡片：标题行 + 更新时间 + 指数/自选分组行情列表。
 */
@Entry(watchlistCardStorage)
@Component
struct WatchlistWidgetCard {
  /** 卡片尺寸（'2*2' / '2*4' / '4*4'） */
  @LocalStorageProp('dimension') dimension: string = '2*4';
  /** 指数 1：名称/价格/涨跌幅 */
  @LocalStorageProp('idxName1') idxName1: string = '上证指数';
  @LocalStorageProp('idxPrice1') idxPrice1: string = '--';
  @LocalStorageProp('idxChange1') idxChange1: string = '--';
  /** 指数 2：名称/价格/涨跌幅 */
  @LocalStorageProp('idxName2') idxName2: string = '深证成指';
  @LocalStorageProp('idxPrice2') idxPrice2: string = '--';
  @LocalStorageProp('idxChange2') idxChange2: string = '--';
  /** 指数 3：名称/价格/涨跌幅 */
  @LocalStorageProp('idxName3') idxName3: string = '创业板指';
  @LocalStorageProp('idxPrice3') idxPrice3: string = '--';
  @LocalStorageProp('idxChange3') idxChange3: string = '--';
  /** 指数 4：名称/价格/涨跌幅（仅 4x4 展示） */
  @LocalStorageProp('idxName4') idxName4: string = '科创50';
  @LocalStorageProp('idxPrice4') idxPrice4: string = '--';
  @LocalStorageProp('idxChange4') idxChange4: string = '--';
  /** 自选股 1：名称/价格/涨跌幅 */
  @LocalStorageProp('sName1') sName1: string = '暂无自选';
  @LocalStorageProp('sPrice1') sPrice1: string = '--';
  @LocalStorageProp('sChange1') sChange1: string = '--';
  /** 自选股 2：名称/价格/涨跌幅 */
  @LocalStorageProp('sName2') sName2: string = '暂无自选';
  @LocalStorageProp('sPrice2') sPrice2: string = '--';
  @LocalStorageProp('sChange2') sChange2: string = '--';
  /** 自选股 3：名称/价格/涨跌幅 */
  @LocalStorageProp('sName3') sName3: string = '暂无自选';
  @LocalStorageProp('sPrice3') sPrice3: string = '--';
  @LocalStorageProp('sChange3') sChange3: string = '--';
  /** 自选股 4：名称/价格/涨跌幅（仅 4x4 展示） */
  @LocalStorageProp('sName4') sName4: string = '暂无自选';
  @LocalStorageProp('sPrice4') sPrice4: string = '--';
  @LocalStorageProp('sChange4') sChange4: string = '--';
  /** 自选股 5：名称/价格/涨跌幅（仅 4x4 展示） */
  @LocalStorageProp('sName5') sName5: string = '暂无自选';
  @LocalStorageProp('sPrice5') sPrice5: string = '--';
  @LocalStorageProp('sChange5') sChange5: string = '--';
  /** 自选股 6：名称/价格/涨跌幅（仅 4x4 展示） */
  @LocalStorageProp('sName6') sName6: string = '暂无自选';
  @LocalStorageProp('sPrice6') sPrice6: string = '--';
  @LocalStorageProp('sChange6') sChange6: string = '--';
  /** 更新时间文本 */
  @LocalStorageProp('updateTime') updateTime: string = '';

  /**
   * 2x2：紧凑布局，仅三大指数。
   */
  @Builder compactLayout() {
    Column() {
      QuoteRow({
        labelText: this.idxName1, priceText: this.idxPrice1, changeText: this.idxChange1,
        rowFont: 10, changeColWidth: 50, rowMarginTop: 0
      })
      QuoteRow({
        labelText: this.idxName2, priceText: this.idxPrice2, changeText: this.idxChange2,
        rowFont: 10, changeColWidth: 50
      })
      QuoteRow({
        labelText: this.idxName3, priceText: this.idxPrice3, changeText: this.idxChange3,
        rowFont: 10, changeColWidth: 50
      })
    }
    .width('100%')
  }

  /**
   * 2x4：三大指数 + 自选前三（分割线分组）。
   */
  @Builder wideLayout() {
    Column() {
      // 指数区：前三大指数
      QuoteRow({
        labelText: this.idxName1, priceText: this.idxPrice1, changeText: this.idxChange1,
        rowFont: 11, changeColWidth: 58, rowMarginTop: 0
      })
      QuoteRow({
        labelText: this.idxName2, priceText: this.idxPrice2, changeText: this.idxChange2,
        rowFont: 11, changeColWidth: 58
      })
      QuoteRow({
        labelText: this.idxName3, priceText: this.idxPrice3, changeText: this.idxChange3,
        rowFont: 11, changeColWidth: 58
      })
      Divider()
        .color('#F0F0F0')
        .margin({ top: 6, bottom: 6 })
      // 自选区：前三只
      QuoteRow({
        labelText: this.sName1, priceText: this.sPrice1, changeText: this.sChange1,
        rowFont: 11, changeColWidth: 58, rowMarginTop: 0
      })
      QuoteRow({
        labelText: this.sName2, priceText: this.sPrice2, changeText: this.sChange2,
        rowFont: 11, changeColWidth: 58
      })
      QuoteRow({
        labelText: this.sName3, priceText: this.sPrice3, changeText: this.sChange3,
        rowFont: 11, changeColWidth: 58
      })
    }
    .width('100%')
  }

  /**
   * 4x4：四大指数 + 自选前六（分割线分组）。
   */
  @Builder largeLayout() {
    Column() {
      // 指数区：四大指数
      QuoteRow({
        labelText: this.idxName1, priceText: this.idxPrice1, changeText: this.idxChange1,
        rowFont: 12, changeColWidth: 62, rowMarginTop: 0
      })
      QuoteRow({
        labelText: this.idxName2, priceText: this.idxPrice2, changeText: this.idxChange2,
        rowFont: 12, changeColWidth: 62
      })
      QuoteRow({
        labelText: this.idxName3, priceText: this.idxPrice3, changeText: this.idxChange3,
        rowFont: 12, changeColWidth: 62
      })
      QuoteRow({
        labelText: this.idxName4, priceText: this.idxPrice4, changeText: this.idxChange4,
        rowFont: 12, changeColWidth: 62
      })
      Divider()
        .color('#F0F0F0')
        .margin({ top: 8, bottom: 8 })
      // 自选区：前六只
      QuoteRow({
        labelText: this.sName1, priceText: this.sPrice1, changeText: this.sChange1,
        rowFont: 12, changeColWidth: 62, rowMarginTop: 0
      })
      QuoteRow({
        labelText: this.sName2, priceText: this.sPrice2, changeText: this.sChange2,
        rowFont: 12, changeColWidth: 62
      })
      QuoteRow({
        labelText: this.sName3, priceText: this.sPrice3, changeText: this.sChange3,
        rowFont: 12, changeColWidth: 62
      })
      QuoteRow({
        labelText: this.sName4, priceText: this.sPrice4, changeText: this.sChange4,
        rowFont: 12, changeColWidth: 62
      })
      QuoteRow({
        labelText: this.sName5, priceText: this.sPrice5, changeText: this.sChange5,
        rowFont: 12, changeColWidth: 62
      })
      QuoteRow({
        labelText: this.sName6, priceText: this.sPrice6, changeText: this.sChange6,
        rowFont: 12, changeColWidth: 62
      })
    }
    .width('100%')
  }

  /**
   * 卡片骨架：标题栏（自选看板 + 更新时间）→ 分割线 →
   * 按 dimension 选择尺寸布局；整卡点击经 postCardAction
   * router 拉起 EntryAbility 进入应用主页。
   */
  build() {
    Column() {
      // 标题行：看板名 + 更新时间
      Row() {
        Text('自选看板')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor('#222222')
        Blank()
        Text(this.updateTime)
          .fontSize(9)
          .fontColor('#AAAAAA')
      }
      .width('100%')

      Divider()
        .color('#F0F0F0')
        .margin({ top: 6, bottom: 6 })

      // 按尺寸选择行情列表布局
      if (this.dimension === '2*2') {
        this.compactLayout()
      } else if (this.dimension === '4*4') {
        this.largeLayout()
      } else {
        this.wideLayout()
      }

      Blank()
    }
    .padding(12)
    .width('100%')
    .height('100%')
    .backgroundColor(Color.White)
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      postCardAction(this, {
        'action': 'router',
        'abilityName': 'EntryAbility'
      });
    })
  }
}
