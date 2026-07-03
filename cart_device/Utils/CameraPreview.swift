//
//  CameraPreview.swift
//  CH4-IOT-CART
//
//  Created by kiki on 02/07/26.
//

import SwiftUI
import AVFoundation

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    
    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView(session: session)
        return view
    }
    
    func updateUIView(_ uiView: CameraPreviewView, context: Context) {
        uiView.updatePreviewFrame()
    }
}

class CameraPreviewView: UIView {
    private let captureSession: AVCaptureSession
    private var previewLayer: AVCaptureVideoPreviewLayer?
    
    init(session: AVCaptureSession) {
        self.captureSession = session
        super.init(frame: .zero)
        setupPreview()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupPreview() {
        backgroundColor = .black
        
        let previewLayer = AVCaptureVideoPreviewLayer(session: captureSession)
        previewLayer.frame = bounds
        previewLayer.videoGravity = .resizeAspectFill
        layer.addSublayer(previewLayer)
        self.previewLayer = previewLayer
        
        print("PREVIEW Preview layer created with frame: \(bounds)")
    }
    
    func updatePreviewFrame() {
        previewLayer?.frame = bounds
        print("PREVIEW Updated preview frame to: \(bounds)")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer?.frame = bounds
    }
}
