import { UIAbility, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { FocusNoticeChannel } from './FocusNoticeChannel';

// Only the Live View's explicit WantAgent can reach this private entry.
// Do not attach a Flutter engine, load a page or foreground EntryAbility.
export default class TimerActionAbility extends UIAbility {
  onCreate(want: Want): void {
    try {
      FocusNoticeChannel.handleTimerWant(want);
    } finally {
      this.context.terminateSelf().catch((error: BusinessError) => {
        hilog.warn(0x0000, 'FocusNotice', 'Timer action cleanup failed: %{public}d', error.code);
      });
    }
  }
}
