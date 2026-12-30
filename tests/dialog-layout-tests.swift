let app = NSApplication.shared; app.setActivationPolicy(.accessory)
for isNew in [true, false] {
    let editor = WorkBlockEditor(isNew: isNew, text: isNew ? "" : "这是先前记录的工作进展，需要清楚显示并可以继续编辑。", minute: 650)
    let alert = NSAlert(); alert.messageText = isNew ? "新增时间块" : "修改工作内容"; alert.accessoryView = editor; alert.addButton(withTitle: "确定"); alert.addButton(withTitle: "取消")
    var success = false
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        let w = alert.window; w.contentView!.layoutSubtreeIfNeeded(); w.displayIfNeeded()
        let p = editor.content.convert(NSPoint(x: 10, y: 10), to: w.contentView!)
        let hit = w.contentView!.hitTest(p)
        let focus = w.makeFirstResponder(editor.content)
        editor.content.insertText("测试输入", replacementRange: NSRange(location: 0, length: 0))
        success = editor.content.frame.width >= 400 && editor.content.frame.height >= 120 && hit === editor.content && focus && editor.content.string.contains("测试输入")
        NSApp.stopModal(withCode: .alertFirstButtonReturn)
    }
    _ = alert.runModal(); precondition(success, "输入区域可见、可点击并可输入")
    print("PASS \(isNew ? "新增" : "修改")弹窗尺寸、点击命中、焦点与输入")
}
