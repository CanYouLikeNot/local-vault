import AppKit
import Foundation
let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
for dimension in [16,32,128,256,512] {
    for scale in [1,2]{
        let size=dimension*scale
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let c=NSGraphicsContext(bitmapImageRep:rep)!
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=c
        let g=c.cgContext
        g.scaleBy(x:CGFloat(size)/1024,y:CGFloat(size)/1024)
        let bounds=CGRect(x:54,y:54,width:916,height:916)
        let shape=NSBezierPath(roundedRect:bounds,xRadius:211,yRadius:211)
        NSGradient(starting:NSColor(red:0.065,green:0.22,blue:0.2,alpha:1),ending:NSColor(red:0.12,green:0.49,blue:0.405,alpha:1))!.draw(in:shape,angle:65)
        NSColor.white.withAlphaComponent(0.22).setStroke();shape.lineWidth=8;shape.stroke()
        let gold=NSColor(red:0.96,green:0.83,blue:0.53,alpha:1)
        let a=NSBezierPath();a.move(to:.init(x:363,y:499));a.line(to:.init(x:363,y:631));a.appendArc(withCenter:.init(x:512,y:631),radius:149,startAngle:180,endAngle:0,clockwise:true);a.line(to:.init(x:661,y:499));a.lineWidth=63;gold.setStroke();a.stroke()
        let body=NSBezierPath(roundedRect:.init(x:252,y:227,width:520,height:360),xRadius:90,yRadius:90)
        NSGradient(starting:NSColor(red:0.78,green:0.94,blue:0.86,alpha:1),ending:.white)!.draw(in:body,angle:75)
        NSColor(red:0.06,green:0.31,blue:0.25,alpha:1).setFill()
        NSBezierPath(roundedRect:.init(x:488,y:325,width:48,height:103),xRadius:24,yRadius:24).fill()
        NSBezierPath(ovalIn:.init(x:457,y:387,width:110,height:110)).fill()
        c.flushGraphics();NSGraphicsContext.restoreGraphicsState()
        let suffix=scale==1 ? "":"@2x"
        let file=folder.appendingPathComponent("icon_\(dimension)x\(dimension)\(suffix).png")
        try rep.representation(using:.png,properties:[:])!.write(to:file)
    }
}

