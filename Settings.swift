import SwiftUI
import ServiceManagement

struct SettingsView: View {
    let host:App
    @ObservedObject var lib:Library
    @AppStorage("hold") var hold = 0.32
    @AppStorage("limit") var limit = 100
    @AppStorage("days") var days = 30
    @AppStorage("separator") var separator = "\n"
    @AppStorage("excluded") var excluded = ""
    @AppStorage("stay") var stay = false
    @AppStorage("groupClips") var grouped = true
    @State var login = SMAppService.mainApp.status == .enabled
    @State var loginError = ""
    @State var clear = false
    @State var includePins = false
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:13) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:56,height:56)
                VStack(alignment:.leading,spacing:4) {
                    Text("VelaPaste").font(.system(size:23,weight:.semibold))
                    Text("长按 ⌘V，在输入光标旁翻看剪贴板。").foregroundStyle(.secondary)
                }
                Spacer()
                Button("打开历史") { host.settings?.orderOut(nil); host.openManual() }
            }
            Picker("",selection:$lib.settingsTab) {
                Text("使用").tag(0); Text("偏好设置").tag(1); Text("外观与动效").tag(3); Text("工具").tag(4); Text("隐私与存储").tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            Group {
                if lib.settingsTab == 0 { guide }
                else if lib.settingsTab == 1 { controls }
                else if lib.settingsTab == 3 {
                    AppearanceView(theme:Binding(get:{lib.theme},set:{host.applyTheme($0)}),
                                   surface:Binding(get:{lib.surface},set:{
                                       lib.surface = $0
                                       prefs.set($0.rawValue,forKey:"surface")
                                   }),selection:Binding(get:{lib.selectionColor},set:{
                                       lib.selectionColor = $0
                                       if !host.test { prefs.set($0.hex,forKey:SelectionColor.key) }
                                   })).environment(\.selectionColor,lib.selectionColor)
                }
                else if lib.settingsTab == 4 { ToolSettings(host:host) }
                else { privacy }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            Divider()
            HStack {
                Circle().fill(lib.paused || !lib.hasAccess ? Color.orange : Color.green).frame(width:7,height:7)
                Text(lib.paused ? "记录已暂停" : lib.hasAccess ? "快捷键已就绪" : "辅助功能待开启").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("完成") { host.settings?.close() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:516,height:652).background(Color(nsColor:.windowBackgroundColor))
    }
    var guide:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                VStack(alignment:.leading,spacing:5) {
                    Text(lib.hasAccess ? "辅助功能已开启" : "开启辅助功能").font(.headline)
                    Text(lib.hasAccess ? "现在可以检测长按，并粘贴回原来的应用。" : "在系统设置中打开「VelaPaste」，用于全局快捷键和自动粘贴。").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Spacer()
                if !lib.hasAccess { Button("前往授权") { host.requestAccess() }.buttonStyle(.borderedProminent) }
                else { Image(systemName:"checkmark.circle.fill").foregroundStyle(.green).font(.title2) }
            }.padding(13).background(blue.opacity(0.075),in:RoundedRectangle(cornerRadius:12))
            shortcut("短按 ⌘V","照常粘贴")
            shortcut("长按 ⌘V","打开历史，松开 V，继续按住 ⌘")
            shortcut("V  /  ⇧V","下一项 / 上一项，首尾循环")
            shortcut("再次长按 V","标记或取消，可依次选多项")
            shortcut("松开 ⌘",stay ? "保留窗口，按回车确认" : "粘贴当前项，或按标记顺序粘贴")
            shortcut("F  /  空格  /  X","搜索 / 预览 / 转换格式或图片识字")
            shortcut("P  /  ⌫  /  Esc","置顶 / 删除 / 取消")
            shortcut("C  /  ⇧↵  /  `","仅拷贝 / 纯文本粘贴 / 切换分类")
        }
    }
    func shortcut(_ keys:String,_ explain:String) -> some View {
        HStack(spacing:14) {
            Text(keys).font(.system(size:12.5,weight:.medium)).frame(width:102,alignment:.trailing)
            Text(explain).foregroundStyle(.secondary).font(.system(size:12.5))
        }
    }
    var controls:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Text("长按时长")
                Slider(value:$hold,in:0.18...0.8,step:0.02)
                Text("\(Int((hold*1000).rounded())) 毫秒").monospacedDigit().frame(width:72)
            }
            Toggle("松开 ⌘ 后保持窗口，按回车再粘贴",isOn:$stay)
            Toggle("连续拷贝的同类内容并排显示",isOn:$grouped)
            Picker("多条文本之间插入",selection:$separator) {
                Text("换行").tag("\n"); Text("空行").tag("\n\n"); Text("空格").tag(" "); Text("不分隔").tag("")
            }
            Toggle("登录时启动 VelaPaste",isOn:Binding(get:{login},set:{ value in
                do {
                    if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    login = SMAppService.mainApp.status == .enabled
                    loginError = SMAppService.mainApp.status == .requiresApproval ? "请在系统设置 → 登录项中允许 VelaPaste。" : ""
                } catch { loginError = error.localizedDescription }
            }))
            if !loginError.isEmpty { Text(loginError).font(.caption).foregroundStyle(.orange) }
            Divider()
            Toggle("暂停记录和快捷键",isOn:$lib.paused).onChange(of:lib.paused) { _,_ in host.sync() }
            Text("暂停期间不会保存新的拷贝。菜单栏的双页图标可随时打开历史或恢复记录。").foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
        }
    }
    var privacy:some View {
        VStack(alignment:.leading,spacing:14) {
            VStack(spacing:6) {
                HStack {
                    Text("保留条数").font(.headline)
                    Spacer()
                    Text("\(limit) 条").font(.system(size:15,weight:.semibold)).foregroundStyle(accentInk).monospacedDigit()
                    Stepper("保留条数",value:$limit,in:10...100).labelsHidden()
                }
                HStack {
                    Text("10")
                    Slider(value:Binding(get:{Double(limit)},set:{limit = retentionCount(Int($0.rounded()))}),in:10...100)
                        .accessibilityLabel("保留条数").accessibilityValue("\(limit) 条")
                    Text("100")
                }.monospacedDigit()
            }
            Picker("保留时间",selection:$days) { Text("不限").tag(0); ForEach([1,7,14,30,90,365],id:\.self){ Text("\($0) 天").tag($0) } }
            Text("按单条内容计数，同栏内的每项各算一条。普通历史最多 128 MB，新增记录或重启时清理超额内容。置顶项不自动清理。").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Text("忽略这些应用").font(.headline)
            TextField("应用名称或 Bundle ID，用逗号分隔",text:$excluded)
            Text("默认跳过常见密码管理器和带保密标记的内容。普通文本中的密码仍可能被记录。历史和本地密钥存放在当前用户的应用支持目录，不上传。").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if !lib.status.isEmpty { Text(lib.status).foregroundStyle(.orange) }
            Spacer()
            HStack {
                Toggle("包括置顶项",isOn:$includePins)
                Spacer()
                Button("清空历史…",role:.destructive) { clear = true }
            }.alert(includePins ? "清空所有记录，包括置顶项？" : "清空未置顶的记录？",isPresented:$clear) {
                Button("取消",role:.cancel){}
                Button("清空",role:.destructive){ lib.clear(unpinnedOnly:!includePins) }
            } message:{ Text("此操作无法撤销。系统剪贴板中的内容会保留。") }
        }
    }
}

private struct ToolSettings:View {
    let host:App
    @AppStorage("islandEnabled") var island = false
    @AppStorage("pictureFiles") var files = true
    @AppStorage("pictureEdit") var edit = true
    @AppStorage("pictureStitch") var stitch = true
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            Text("图片工具").font(.headline)
            tool("智能拼接","标记两张以上图片，点底栏的「拼接」。也可以从图片分组直接拼接。", "rectangle.on.rectangle", $stitch)
            tool("局部复制与抠图","右键图片打开工具，拖动框选后直接拷贝，或提取透明背景的主体。","crop", $edit)
            tool("图片生成文件","从历史拖出 PNG 文件。图片工具支持另存为、拖出 JPEG 和限制大小。","photo", $files)
            Divider()
            tool("收藏岛","将历史记录拖到屏幕右侧的小岛，点按展开或拷贝。全部拖出时，文字转为 TXT，图片转为 PNG，文件使用原文件。","tray.full", $island)
                .onChange(of:island) { _,_ in host.setIsland(false) }
            Text("收藏岛临时保存在内存中，关闭功能或退出后清空。拖出的临时文件保留约 30 分钟，退出后会在下次运行时继续清理。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
    func tool(_ title:String,_ caption:String,_ symbol:String,_ enabled:Binding<Bool>) -> some View {
        HStack(alignment:.top,spacing:10) {
            Image(systemName:symbol).frame(width:26,height:22).foregroundStyle(.secondary)
            VStack(alignment:.leading,spacing:4) {
                Text(title).fontWeight(.medium)
                Text(caption).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:4)
            Toggle(title,isOn:enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}
