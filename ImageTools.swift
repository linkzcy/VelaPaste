import AppKit
import ImageIO
import UniformTypeIdentifiers
import Vision
import CoreImage

struct PictureError: LocalizedError {
    let message:String
    init(_ message:String) { self.message = message }
    var errorDescription:String? { message }
}

enum LayoutMode:String,CaseIterable {
    case smart = "智能长图", vertical = "竖排", horizontal = "横排", grid = "宫格"
}
struct Montage {
    let image:CGImage
    let seams:Int
}

// Each row is sampled across the whole width. Preserve vertical resolution so
// even small overlaps line up on the original pixel grid.
private struct Scanlines {
    let height:Int
    let samples:[UInt8]
    static let width = 72
    init(_ image:CGImage) throws {
        height = image.height
        let width = Self.width
        var bytes = [UInt8](repeating:0,count:height*width*4)
        try bytes.withUnsafeMutableBytes { buffer in
            guard let c = CGContext(data:buffer.baseAddress,width:width,height:image.height,bitsPerComponent:8,
                bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw PictureError("无法分析图片")
            }
            c.interpolationQuality = .low
            c.draw(image,in:CGRect(x:0,y:0,width:width,height:image.height))
        }
        samples = bytes
    }
    func distance(_ y:Int,_ b:Self,_ j:Int,step:Int = 1) -> Int {
        let start = y*Self.width*4, next = j*Self.width*4
        var sum = 0
        for x in stride(from:0,to:Self.width,by:step) {
            let a = start+x*4, k = next+x*4
            for i in 0..<4 { sum += abs(Int(samples[a+i])-Int(b.samples[k+i])) }
        }
        return sum*step
    }
    // Return a pair of cut coordinates, not a trim count. This can drop a
    // repeated fixed toolbar at the top and bottom of scrolling screenshots.
    func seam(with b:Self) -> (Int,Int)? {
        let h = min(height,b.height), unit = Self.width * 3
        guard h >= 48 else { return nil }
        var top = 0, bottom = 0
        if height == b.height {
            while top < h/5 && distance(top,b,top) < unit { top += 1 }
            while bottom < h/5 && distance(h-1-bottom,b,h-1-bottom) < unit { bottom += 1 }
        }
        let end = height-bottom
        let minimum = max(18,min(80,h/12))
        let limit = min(end-top,b.height-top-bottom)
        guard limit >= minimum else { return nil }
        var scores = [(n:Int,score:Double)]()
        for n in minimum...limit {
            let start = end-n
            // Reject unrelated pairs cheaply before full-resolution verification.
            var misses = 0
            for i in 0..<16 {
                let offset = (2*i+1)*n/32
                if distance(start+offset,b,top+offset,step:3) > 4*unit { misses += 1 }
                if misses > 2 { break }
            }
            if misses > 2 { continue }
            var error = 0, details = 0, bad = 0
            let strideSize = max(1,n/150)
            var count = 0
            for i in stride(from:0,to:n,by:strideSize) {
                let d = distance(start+i,b,top+i)
                error += min(12*unit,d); count += 1
                if d > 5*unit { bad += 1 }
                if i >= strideSize && distance(start+i,self,start+i-strideSize) > unit { details += 1 }
                if bad > 10 { break }
            }
            let mean = Double(error)/Double(count*unit)
            guard bad <= count/15, mean < 1.5, details >= max(6,count/10) else { continue }
            scores.append((n,mean))
        }
        guard let best = scores.min(by: { $0.score < $1.score }),
              !scores.contains(where:{ abs($0.n-best.n) > 2 && $0.score < best.score+0.20 }) else { return nil }
        let start = end-best.n
        var bad = 0
        for i in 0..<best.n where distance(start+i,b,top+i) > unit*5 { bad += 1 }
        guard bad <= best.n/16 else { return nil }
        let middle = best.n/2
        return (start+middle,top+middle)
    }
}

enum Pictures {
    static let maxPixels = 48_000_000
    static func decode(_ data:Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil),
              let metadata = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w = metadata[kCGImagePropertyPixelWidth] as? Int,let h = metadata[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, max(w,h) <= 65535, w*h <= maxPixels else { throw PictureError("图片损坏或尺寸过大，请先缩小图片。") }
        let opts:[CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:max(w,h)]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source,0,opts as CFDictionary) else { throw PictureError("无法读取图片") }
        return image
    }
    static func encode(_ image:CGImage, jpegQuality:Double? = nil) throws -> Data {
        let out = NSMutableData()
        let type = jpegQuality == nil ? UTType.png : UTType.jpeg
        guard let dest = CGImageDestinationCreateWithData(out,type.identifier as CFString,1,nil) else { throw PictureError("无法创建图片文件") }
        var options:[CFString:Any] = [:]
        if let jpegQuality {
            options[kCGImageDestinationLossyCompressionQuality] = jpegQuality
            options[kCGImageDestinationBackgroundColor] = CGColor(gray:1,alpha:1)
        }
        CGImageDestinationAddImage(dest,image,options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw PictureError("图片编码失败") }
        return out as Data
    }
    static func subject(_ image:CGImage) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage:image,options:[:])
        try handler.perform([request])
        guard let result = request.results?.first,!result.allInstances.isEmpty else {
            throw PictureError("没有找到清晰的主体。试试先框选一个物体。")
        }
        let buffer = try result.generateMaskedImage(ofInstances:result.allInstances,from:handler,croppedToInstancesExtent:true)
        let ci = CIImage(cvPixelBuffer:buffer)
        guard let output = CIContext().createCGImage(ci,from:ci.extent) else { throw PictureError("无法提取主体") }
        return output
    }
    static func region(_ selection:CGRect,in image:CGImage) -> CGRect {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return CGRect(x:selection.minX*w,y:selection.minY*h,width:selection.width*w,height:selection.height*h)
            .integral.intersection(CGRect(x:0,y:0,width:w,height:h))
    }
    static func crop(_ image:CGImage,_ selection:CGRect?) throws -> CGImage {
        guard let selection else { return image }
        let rect = region(selection,in:image)
        guard !rect.isEmpty,let result = image.cropping(to:rect) else { throw PictureError("请重新框选图片区域") }
        return result
    }
    static func join(_ images:[CGImage],mode:LayoutMode,gap:Int = 0,radius:Int = 0) throws -> Montage {
        guard let first = images.first else { throw PictureError("请先标记图片") }
        if images.count == 1 { return Montage(image:first,seams:0) }
        var starts = Array(repeating:0,count:images.count), ends = images.map(\.height)
        var seams = 0
        if mode == .smart {
            var prior = try Scanlines(first)
            for i in 1..<images.count {
                let next = try Scanlines(images[i])
                if images[i-1].width == images[i].width,
                   let (a,b) = prior.seam(with:next),a > starts[i-1],b < ends[i] {
                    ends[i-1] = a; starts[i] = b; seams += 1
                }
                prior = next
            }
        }
        let padding = mode == .smart ? 0 : max(0,gap)
        let cellW = images.map(\.width).max()!, cellH = images.map(\.height).max()!
        let cols = Int(ceil(sqrt(Double(images.count))))
        var boxes = [CGRect](), w = 0,h = 0
        for (i,img) in images.enumerated() {
            let x:Int,y:Int, height = ends[i]-starts[i]
            switch mode {
            case .horizontal: x = w; y = (cellH-height)/2; w += img.width+padding; h = cellH
            case .grid:
                x = i%cols*(cellW+padding)+(cellW-img.width)/2
                y = i/cols*(cellH+padding)+(cellH-height)/2
                w = cols*(cellW+padding)-padding; h = (i/cols+1)*(cellH+padding)-padding
            default: x = (cellW-img.width)/2; y = h; h += height+padding; w = cellW
            }
            boxes.append(CGRect(x:x,y:y,width:img.width,height:height))
        }
        if mode == .horizontal { w -= padding }
        if mode == .vertical { h -= padding }
        guard max(w,h) <= 65535,w*h <= maxPixels,
              let context = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw PictureError("拼图过大，请分批拼接或换一种排列。")
        }
        for (i,img) in images.enumerated() {
            var box = boxes[i]; box.origin.y = CGFloat(h)-box.maxY
            let source = CGRect(x:0,y:starts[i],width:img.width,height:ends[i]-starts[i])
            guard let crop = img.cropping(to:source) else { throw PictureError("无法裁剪重叠区域") }
            context.saveGState()
            if mode != .smart && radius > 0 {
                let r = min(CGFloat(radius),min(box.width,box.height)*0.5)
                context.addPath(CGPath(roundedRect:box,cornerWidth:r,cornerHeight:r,transform:nil))
                context.clip()
            }
            context.draw(crop,in:box)
            context.restoreGState()
        }
        guard let image = context.makeImage() else { throw PictureError("合成失败") }
        return Montage(image:image,seams:seams)
    }
}
