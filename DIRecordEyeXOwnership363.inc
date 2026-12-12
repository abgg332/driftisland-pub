/* Only arbitrate the legacy recording VIDEO overlay. Keep the original recOn
 * preference/material intact; GIF/PNG/image overlays are owned by RecordEyeX
 * while one of its material modes is active. Never gate music/audio analyzers. */
static BOOL diRecordEyeXOwnsIndicator363(void) {
    static CFTimeInterval checked = 0;
    static BOOL owns = NO;
    CFTimeInterval now = CACurrentMediaTime();
    if (checked && now - checked < 0.5) return owns;
    checked = now;
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.wkk.recordeyex.plist"];
    BOOL on = d[@"enabled"] ? [d[@"enabled"] boolValue] : YES;
    BOOL seq = [d[@"sequenceEnabled"] boolValue] && [d[@"selectedSequence"] length] > 0;
    BOOL photo = ![d[@"sequenceEnabled"] boolValue] &&
        (d[@"photoEnabled"] ? [d[@"photoEnabled"] boolValue] : YES) && [d[@"selectedPhoto"] length] > 0;
    owns = on && (seq || photo);
    return owns;
}
