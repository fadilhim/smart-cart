//
//  ProductDetector.swift
//  CH4-IOT-CART
//
//  Created by kiki on 02/07/26.
//

import SwiftUI
import AVFoundation
import Vision
import SwiftData
import Combine

class ProductDetector: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    @Published var detectedItemName: String = "Waiting for product..."
    @Published var detectedConfidence: Float = 0.0
    @Published var currentlyVisibleItems: String = ""
    
    let captureSession = AVCaptureSession()
    private let visionQueue = DispatchQueue(label: "com.smartcart.visionQueue")
    
    var cartManager: CartManager?
    private var currentlyVisibleObjects: Set<String> = []
    
    private var lastProcessingTime: Date = Date.distantPast
    private var lastDebugLogTime: Date = Date.distantPast
    private let processingInterval: TimeInterval = 0.5
    
    private lazy var detectionModel: VNCoreMLModel = {
        do {
            let config = MLModelConfiguration()
            let model = try SKUDetector2(configuration: config).model
            return try VNCoreMLModel(for: model)
        } catch {
            print("REAR CAM Failed to load CoreML model: \(error)")
            fatalError("Failed to load CoreML model: \(error)")
        }
    }()
    
    override init() {
        super.init()
//        setupCamera()
    }
    
    func startScanning() {
        setupCamera()

        DispatchQueue.global(qos: .userInitiated).async {
            self.captureSession.startRunning()
        }
    }

    func stopScanning() {
        DispatchQueue.global(qos: .userInitiated).async {
            self.captureSession.stopRunning()
        }
    }
    
    private func setupCamera() {
        print("REAR CAM Setting up camera...")
        
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        guard status == .authorized else {
            print("REAR CAM Camera not authorized!")
            return
        }
        
        var camera: AVCaptureDevice? = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        if camera == nil { camera = AVCaptureDevice.default(for: .video) }
        
        guard let cameraDevice = camera else {
            print("REAR CAM No camera available")
            return
        }
        
        guard let input = try? AVCaptureDeviceInput(device: cameraDevice) else {
            print("REAR CAM Cannot create camera input")
            return
        }
        
        captureSession.beginConfiguration()
        if captureSession.canAddInput(input) { captureSession.addInput(input) }
        
        let output = AVCaptureVideoDataOutput()
        output.setSampleBufferDelegate(self, queue: visionQueue)
        output.alwaysDiscardsLateVideoFrames = true
        
        if captureSession.canAddOutput(output) { captureSession.addOutput(output) }
        
        captureSession.commitConfiguration()
        
        DispatchQueue.global(qos: .userInitiated).async {
            self.captureSession.startRunning()
            print("REAR CAM session started!")
        }
    }
    
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        
        guard now.timeIntervalSince(lastProcessingTime) >= processingInterval else { return }
        lastProcessingTime = now
        
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        
        let request = VNCoreMLRequest(model: detectionModel) { [weak self] request, error in
            guard let results = request.results as? [VNRecognizedObjectObservation] else { return }
            
            let detections = results.filter { $0.confidence > 0.4 }
            let debugNow = Date()
            if debugNow.timeIntervalSince(self?.lastDebugLogTime ?? .distantPast) >= 1.0 {
                self?.lastDebugLogTime = debugNow
                let debugLabels = detections.map { observation in
                    let label = observation.labels.first?.identifier ?? "Unknown"
                    return "\(label) (\(String(format: "%.2f", observation.confidence)))"
                }
                print("REAR CAM processed frame. Detections: \(debugLabels.isEmpty ? "none" : debugLabels.joined(separator: ", "))")
            }
            
            DispatchQueue.main.async {
                let labels = detections.map { $0.labels.first?.identifier ?? "Unknown" }
                self?.currentlyVisibleItems = labels.joined(separator: ", ")
                
                if let topResult = detections.first {
                    let label = topResult.labels.first?.identifier ?? "Unknown"
                    self?.detectedItemName = label
                    self?.detectedConfidence = topResult.confidence
                } else {
                    self?.detectedItemName = "No items detected"
                    self?.detectedConfidence = 0
                }
            }
            
            let currentDetections = Set(detections.map { $0.labels.first?.identifier ?? "Unknown" })
            
            guard let self = self else { return }
            let newlyEnteredItems = currentDetections.subtracting(self.currentlyVisibleObjects)
            
            for newItem in newlyEnteredItems {
                print("🔍 [REAR CAMERA] New item entered cart: \(newItem)")
                DispatchQueue.main.async {
                    self.cartManager?.verifyItemInCart(detectedItemName: newItem)
                }
            }
            
            self.currentlyVisibleObjects = currentDetections
        }
        
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)
        try? handler.perform([request])
    }
}
