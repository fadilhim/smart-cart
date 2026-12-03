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
    
    var verificationCoordinator: VerificationCoordinator?
    private var lastProcessingTime: Date = Date.distantPast
    private var lastDebugLogTime: Date = Date.distantPast
    private let processingInterval: TimeInterval = 0.5
    /// A capture session takes its input and output once. Read and written only on `captureQueue`, so a start after
    /// a stop resumes the same session instead of stacking a second video output on it.
    private var isCameraConfigured = false
    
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
    }
    
    /// Every configuration, start and stop runs on this one serial queue. A settle can ask for a stop and a resume
    /// for a start in the same run loop, and only a serial queue keeps them in the order they were asked for.
    private let captureQueue = DispatchQueue(label: "com.smartcart.capture")

    func startScanning() {
        applyRunningState(true)
    }

    func stopScanning() {
        applyRunningState(false)
    }

    /// Idempotent by design: a scan, a resume and Retry all ask for the same state, so the session is configured
    /// once and only started or stopped when it is not already where it is wanted.
    private func applyRunningState(_ running: Bool) {
        captureQueue.async { [weak self] in
            guard let self else { return }
            if running {
                guard self.configureCamera() else { return }
            }
            guard self.captureSession.isRunning != running else { return }
            if running {
                self.captureSession.startRunning()
                print("REAR CAM session started!")
            } else {
                self.captureSession.stopRunning()
                print("REAR CAM session stopped")
            }
        }
    }
    
    /// Adds the input and output to the capture session once. Runs on `captureQueue`. Returns false when there is no
    /// authorized camera, so a start request does nothing instead of reaching a session that cannot run.
    private func configureCamera() -> Bool {
        guard !isCameraConfigured else { return true }
        
        print("REAR CAM Setting up camera...")
        
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        guard status == .authorized else {
            print("REAR CAM Camera not authorized!")
            return false
        }
        
        var camera: AVCaptureDevice? = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        if camera == nil { camera = AVCaptureDevice.default(for: .video) }
        
        guard let cameraDevice = camera else {
            print("REAR CAM No camera available")
            return false
        }
        
        guard let input = try? AVCaptureDeviceInput(device: cameraDevice) else {
            print("REAR CAM Cannot create camera input")
            return false
        }
        
        captureSession.beginConfiguration()
        if captureSession.canAddInput(input) { captureSession.addInput(input) }
        
        let output = AVCaptureVideoDataOutput()
        output.setSampleBufferDelegate(self, queue: visionQueue)
        output.alwaysDiscardsLateVideoFrames = true
        
        if captureSession.canAddOutput(output) { captureSession.addOutput(output) }
        
        captureSession.commitConfiguration()
        isCameraConfigured = true
        return true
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
            
            let observedAt = Date()
            DispatchQueue.main.async {
                let labels = detections.map { $0.labels.first?.identifier ?? "Unknown" }
                self?.currentlyVisibleItems = labels.joined(separator: ", ")

                guard let topResult = detections.first else {
                    self?.detectedItemName = "No items detected"
                    self?.detectedConfidence = 0
                    return
                }
                let label = topResult.labels.first?.identifier ?? "Unknown"
                self?.detectedItemName = label
                self?.detectedConfidence = topResult.confidence
                // One observation per processed frame, already throttled by `processingInterval`. The detector
                // reports what it sees and nothing else: several agreeing sightings are what the verification
                // core needs before it will vouch for an item.
                self?.verificationCoordinator?.record(label: label, confidence: Double(topResult.confidence), at: observedAt)
            }
        }
        
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)
        try? handler.perform([request])
    }
}
