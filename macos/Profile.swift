import Foundation
import SwiftUI
import AppKit
import ImageIO

// Only the signed-in user's Tailscale profile. Keep account images separate from translation.
final class PortraitRequest: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let limit = 2_097_152
    static let providers: Set<String> = ["lh1.googleusercontent.com","lh2.googleusercontent.com","lh3.googleusercontent.com",
        "lh4.googleusercontent.com","lh5.googleusercontent.com","lh6.googleusercontent.com",
        "avatars.githubusercontent.com","secure.gravatar.com","www.gravatar.com","gravatar.com"]
    static func trusted(_ value:String) -> URL? {
        guard value.utf8.count <= 4096,let u=URL(string:value),u.scheme?.lowercased()=="https",
              let host=u.host?.lowercased(),providers.contains(host),u.user==nil,u.password==nil,
              u.port==nil||u.port==443,u.fragment==nil else{return nil}
        return u
    }
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
    static func decode(_ bytes:Data)->CGImage? {
        guard !bytes.isEmpty,bytes.count<=limit,
              let input=CGImageSourceCreateWithData(bytes as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
              let type=CGImageSourceGetType(input) as String?, ["public.jpeg","public.png","com.compuserve.gif","org.webmproject.webp"].contains(type),
              let props=CGImageSourceCopyPropertiesAtIndex(input,0,nil) as? [CFString:Any],
              let h=props[kCGImagePropertyPixelHeight] as? Int,let w=props[kCGImagePropertyPixelWidth] as? Int,
              min(w,h)>=8, max(w,h)<=4096 else{return nil}
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
                                     kCGImageSourceThumbnailMaxPixelSize:256,kCGImageSourceShouldCacheImmediately:true]
        return CGImageSourceCreateThumbnailAtIndex(input,0,options as CFDictionary)
    }
    static func fetch(_ url: URL) async -> CGImage? {
        guard trusted(url.absoluteString) != nil else{return nil}
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil
        config.httpCookieStorage=nil
        config.httpShouldSetCookies=false
        config.urlCredentialStorage=nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=9
        config.timeoutIntervalForResource=14
        let session=URLSession(configuration:config,delegate:PortraitRequest(),delegateQueue:nil)
        defer{session.invalidateAndCancel()}
        var request=URLRequest(url:url)
        request.setValue("image/jpeg, image/png, image/gif, image/webp", forHTTPHeaderField:"Accept")
        request.setValue("TailnetCN/1.3",forHTTPHeaderField:"User-Agent")
        do{
            let (stream,r)=try await session.bytes(for:request)
            guard (r as? HTTPURLResponse)?.statusCode==200,
                  let type=r.mimeType, type.hasPrefix("image/"),
                  r.expectedContentLength<=Int64(limit) else {return nil}
            var bytes=Data()
            for try await byte in stream {
                guard bytes.count<limit,!Task.isCancelled else{return nil}
                bytes.append(byte)
            }
            return decode(bytes)
        }catch{return nil}
    }
}

final class AccountPortrait: ObservableObject {
    @Published private(set) var image:NSImage?
    private var identity=""
    private var mark=UUID()
    private var next=Date.distantPast
    private var job:Task<Void,Never>?
    deinit {job?.cancel()}

    // Draw at the menu's current backing scale. Retain only this account's image.
    @MainActor func menuImage(diameter:CGFloat=22) -> NSImage? {
        guard let image, min(image.size.width,image.size.height)>0 else{return nil}
        let size=NSSize(width:diameter,height:diameter)
        let side=min(image.size.width,image.size.height)
        let source=NSRect(x:(image.size.width-side)/2,y:(image.size.height-side)/2,width:side,height:side)
        let thumb=NSImage(size:size,flipped:false) { rect in
            NSGraphicsContext.saveGraphicsState()
            defer {NSGraphicsContext.restoreGraphicsState()}
            NSGraphicsContext.current?.imageInterpolation = .high
            NSBezierPath(ovalIn:rect).addClip()
            image.draw(in:rect,from:source,operation:.sourceOver,fraction:1)
            let border=NSBezierPath(ovalIn:rect.insetBy(dx:0.3,dy:0.3))
            NSColor.labelColor.withAlphaComponent(0.15).setStroke()
            border.lineWidth=0.6
            border.stroke()
            return true
        }
        thumb.isTemplate=false
        return thumb
    }
    @MainActor func sync(login:String, source:String) {
        let current=login.isEmpty || source.isEmpty ? "" : login+"\n"+source
        if current != identity {
            identity=current; mark=UUID()
            job?.cancel();job=nil
            if image != nil{image=nil}
            next = .distantPast
        }
        guard !current.isEmpty,job==nil,Date()>=next,let url=PortraitRequest.trusted(source) else{return}
        let ticket=mark
        job=Task{ @MainActor [weak self] in
            let result=await PortraitRequest.fetch(url)
            guard !Task.isCancelled, let self,self.mark==ticket else{return}
            self.job=nil
            if let result {
                self.image=NSImage(cgImage:result,size:NSSize(width:result.width,height:result.height))
            }
            self.next=Date().addingTimeInterval(result == nil ? 300 : 3600)
        }
    }
}

struct AccountPortraitView:View {
    @ObservedObject var portrait:AccountPortrait
    let name:String
    let login:String
    let size:CGFloat
    @Environment(\.colorScheme) var theme
    var fallback:String {
        let text=name.trimmingCharacters(in:.whitespacesAndNewlines)
        let words=text.split(whereSeparator:{$0.isWhitespace})
        if words.count>=2 && size>=44 {return (String(words[0].prefix(1))+String(words[words.count-1].prefix(1))).uppercased()}
        return String((text.isEmpty ? login:text).prefix(1)).uppercased()
    }
    var body:some View {
        ZStack{
            if portrait.image == nil {
                Circle().fill(LinearGradient(colors:[Color(nsColor:.systemBlue),Color(nsColor:.systemIndigo)],startPoint:.top,endPoint:.bottom))
            } else {
                Circle().fill(Color(nsColor:.controlBackgroundColor))
            }
            if let pic=portrait.image {
                Image(nsImage:pic).resizable().interpolation(.high).scaledToFill().frame(width:size,height:size)
            }else if fallback.isEmpty{
                Image(systemName:"person.fill").font(.system(size:size*0.52)).foregroundStyle(.white)
            }else{
                Text(fallback).font(.system(size:size*0.44,weight:.medium)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.65).padding(.horizontal,2)
            }
        }
        .frame(width:size,height:size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(theme == .dark ? .white.opacity(0.17):.black.opacity(0.1),lineWidth:0.6))
        .contentShape(Circle())
        .accessibilityHidden(true)
    }
}
