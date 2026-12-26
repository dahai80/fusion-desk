
import { PastePlugin } from '../plugins/PastePlugin'
import common from '@ohos.app.ability.common';
import { FlutterPage } from '@ohos/flutter_ohos'

let storage = LocalStorage.getShared()
const EVENT_BACK_PRESS = 'EVENT_BACK_PRESS'

@Entry(storage)
@Component
struct Index {
  private context = getContext(this) as common.UIAbilityContext
  @LocalStorageLink('viewId') viewId: string = "";

  @StorageLink('fusionPasteVisible') pasteVisible: boolean = false

  aboutToDisappear(): void {
    PastePlugin.cancel()
  }

  build() {
    Stack() {
      FlutterPage({ viewId: this.viewId })
      if (this.pasteVisible) {
        Column() {
          Row({ space: 20 }) {
            Button('取消').onClick(() => PastePlugin.cancel())
            PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE,
              buttonType: ButtonType.Capsule })
              .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                PastePlugin.complete(result)
              })
          }.padding(18).backgroundColor(Color.White).borderRadius(20)
        }.width('100%').height('100%').backgroundColor('#55000000')
          .justifyContent(FlexAlign.Center)
      }
    }.width('100%').height('100%')
  }

  onBackPress(): boolean {
    if (this.pasteVisible) {
      PastePlugin.cancel()
      return true
    }
    this.context.eventHub.emit(EVENT_BACK_PRESS)
    return true
  }
}