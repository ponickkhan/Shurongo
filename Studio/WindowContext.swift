import SwiftUI
import AppKit
import ScreenCaptureKit

// The system picker supplies a single window. The selection is in-memory only.
// No stream, audio, key events, or unattended capture.
final class WindowPin:NSObject,SCContentSharingPickerObserver{
    @MainActor static let picker=WindowPin()
    @MainActor private weak var target:Session?
    @MainActor private var pending=false
    @MainActor func present(_ s:Session){
        guard !pending else{return}
        target=s;pending=true
        let chooser=SCContentSharingPicker.shared
        var config=SCContentSharingPickerConfiguration()
        config.allowedPickerModes=[.singleWindow]
        config.allowsChangingSelectedContent=false
        chooser.defaultConfiguration=config;chooser.add(self);chooser.isActive=true
        chooser.present(using:.window)
    }
    @MainActor func finish(_ filter:SCContentFilter?,failed:Bool=false){
        guard pending else{return}
        let chooser=SCContentSharingPicker.shared
        chooser.remove(self);chooser.isActive=false;pending=false
        guard let s=target else{return}
        target=nil
        if failed{s.fileWarning="macOS couldn’t open the window picker. Try selecting a region."}
        guard let filter,!s.speaking,!s.saved.archived else{return}
        s.unpinWindow()
        s.pinnedWindow=filter
        Task{await s.refreshWindow()}
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didCancelFor stream:SCStream?){
        Task{@MainActor in self.finish(nil)}
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didUpdateWith filter:SCContentFilter,for stream:SCStream?){
        Task{@MainActor in self.finish(filter)}
    }
    func contentSharingPickerStartDidFailWithError(_ error:Error){
        Task{@MainActor in self.finish(nil,failed:true)}
    }
}
extension Session{
    func unpinWindow(){
        pinnedWindow=nil
        attachments.removeAll{$0.id==frameID}
        frameID=nil
    }
    func refreshWindow()async{
        guard let source=pinnedWindow,!takingFrame,!speaking else{return}
        takingFrame=true
        defer{takingFrame=false}
        attachments.removeAll{$0.id==frameID};frameID=nil
        do{
            let bounds=source.contentRect
            guard bounds.width>1,bounds.height>1 else{throw Issue.message("The window is unavailable.")}
            let ratio=min(CGFloat(source.pointPixelScale),2400/max(bounds.width,bounds.height))
            let config=SCStreamConfiguration()
            config.width=max(1,Int(bounds.width*ratio));config.height=max(1,Int(bounds.height*ratio))
            config.showsCursor=false;config.ignoreShadowsSingleWindow=true
            let image=try await SCScreenshotManager.captureImage(contentFilter:source,configuration:config)
            guard pinnedWindow===source,!speaking else{return}
            let bitmap=NSBitmapImageRep(cgImage:image)
            var bytes=bitmap.representation(using:.png,properties:[:]),mime="image/png",name="Window.png"
            if (bytes?.count ?? 0)>4194304{
                bytes=bitmap.representation(using:.jpeg,properties:[.compressionFactor:0.9]);mime="image/jpeg";name="Window.jpg"
            }
            guard let bytes,bytes.count<=4194304 else{throw Issue.message("Select a smaller region.")}
            let frame=Attachment(name:name,data:bytes,mime:mime,text:nil)
            attachments=try Attachment.adding(frame,to:attachments)
            frameID=frame.id;fileWarning=""
        }catch{
            if pinnedWindow===source{fileWarning="No snapshot attached. "+error.localizedDescription}
        }
    }
}
struct ContextStatus:View{
    @ObservedObject var s:Session
    var body:some View{
        if s.pinnedWindow != nil{
            HStack(spacing:5){
                symbol("macwindow",13).foregroundStyle(blue)
                Text(s.takingFrame ? "Capturing…":"Pinned window").font(.callout)
                Spacer()
                Button("Refresh"){Task{await s.refreshWindow()}}.controlSize(.small).disabled(s.speaking || s.takingFrame)
                Tool("xmark","Unpin and discard pending snapshot"){s.unpinWindow()}
            }.help("Refresh adds a single frame for you to review before sending.")
        }
        if !s.links.isEmpty{
            let count=s.offers(s.mode).count
            Button{s.toolSheet=true}label:{
                HStack(spacing:6){
                    symbol("puzzlepiece.extension",12)
                    Text(s.links.map(\.label).joined(separator:", ")).lineLimit(1)
                    Spacer(minLength:0)
                    Text(count>0 ? "\(count) tools":s.links.contains(where:{$0.online}) ? "Paused":"Disconnected")
                    symbol("chevron.right",10)
                }.foregroundStyle(count>0 ? blue:muted).font(.callout).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Manage chat tools")
        }
    }
}
