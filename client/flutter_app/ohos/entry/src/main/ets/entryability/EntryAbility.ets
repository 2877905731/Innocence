
import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { AbilityConstant, Want } from '@kit.AbilityKit';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { FocusNoticeChannel } from './FocusNoticeChannel';
import { AssistantVaultChannel } from './AssistantVaultChannel';
import { UpdateChannel } from './UpdateChannel';

export default class EntryAbility extends FlutterAbility {
  private focusNotices?: FocusNoticeChannel;
  private assistantVault?: AssistantVaultChannel;
  private updates?: UpdateChannel;
  private initialWant?: Want;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.initialWant = want;
    super.onCreate(want, launchParam);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    super.onNewWant(want, launchParam);
    if (this.focusNotices) this.focusNotices.handleTimerWant(want);
    else this.initialWant = want;
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    super.onWindowStageCreate(windowStage);
    windowStage.getMainWindow().then(async (mainWindow: window.Window) => {
      await mainWindow.setWindowLayoutFullScreen(true);
      await mainWindow.setWindowSystemBarEnable([]);
    }).catch((error: BusinessError) => {
      // Log only an error code; no device/account data or native arguments.
      console.error(`Innocence fullscreen setup failed: ${error.code}`);
    });
  }

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
    this.focusNotices = new FocusNoticeChannel(this.context, flutterEngine);
    if (this.initialWant) {
      this.focusNotices.handleTimerWant(this.initialWant);
      this.initialWant = undefined;
    }
    this.assistantVault = new AssistantVaultChannel(flutterEngine);
    this.updates = new UpdateChannel(flutterEngine);
  }

  cleanUpFlutterEngine(flutterEngine: FlutterEngine): void {
    this.focusNotices?.detach();
    this.assistantVault?.detach();
    this.updates?.detach();
    super.cleanUpFlutterEngine(flutterEngine);
  }
}
