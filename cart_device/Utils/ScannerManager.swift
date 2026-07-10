//
//  ScannerManager.swift
//  CH4-IOT-CART
//
//  Created by kiki on 30/06/26.
//

import SwiftUI
import AVFoundation
import Vision

struct ScannerView: UIViewControllerRepresentable {
    @Binding var scannedCode: String

    func makeUIViewController(context: Context) -> UIViewController {
        let viewController = UIViewController()
        viewController.view.backgroundColor = .black
        DispatchQueue.main.async {
            context.coordinator.setupCamera(in: viewController.view)
        }
        return viewController
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        // Do nothing - prevents multiple camera starts
    }
    
    static func dismantleUIViewController(_ uiViewController: UIViewController, coordinator: Coordinator) {
        coordinator.stopCamera()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
        var parent: ScannerView
        var session: AVCaptureSession?
        var isCameraSetup = false
        
        init(_ parent: ScannerView) {
            self.parent = parent
        }
        
        func setupCamera(in view: UIView) {
            guard !isCameraSetup else { return }
            isCameraSetup = true
            
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            
            if status == .denied || status == .restricted {
                print("Camera permission denied!")
                return
            }

            if status == .notDetermined {
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    if granted {
                        DispatchQueue.main.async {
                            self.setupCamera(in: view)
                        }
                    }
                }
                return
            }

            let session = AVCaptureSession()
            session.sessionPreset = .high

            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
                print("No front camera available")
                return
            }

            guard let input = try? AVCaptureDeviceInput(device: camera) else {
                print("Cannot create camera input")
                return
            }

            if session.canAddInput(input) {
                session.addInput(input)
            }

            let output = AVCaptureVideoDataOutput()
            output.setSampleBufferDelegate(self, queue: DispatchQueue(label: "videoQueue"))
            output.alwaysDiscardsLateVideoFrames = true

            if session.canAddOutput(output) {
                session.addOutput(output)
            }

            let previewLayer = AVCaptureVideoPreviewLayer(session: session)
            previewLayer.frame = view.bounds
            previewLayer.videoGravity = .resizeAspectFill
            if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(0){
                connection.videoRotationAngle = 0.0
            }
            view.layer.addSublayer(previewLayer)

            self.session = session

            DispatchQueue.global(qos: .userInitiated).async {
                session.startRunning()
                print("Front camera session started successfully!")
            }
        }
        
        func stopCamera() {
            guard let session else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                if session.isRunning {
                    session.stopRunning()
                    print("Front camera session stopped.")
                }
            }
        }

        func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            
            let request = VNDetectBarcodesRequest { [weak self] request, error in
                guard let results = request.results as? [VNBarcodeObservation] else { return }
                
                for barcode in results {
                    if let code = barcode.payloadStringValue, !code.isEmpty {
                        print("FRONT SCANNER Auto-detected barcode: \(code)")
                        
                        DispatchQueue.main.async {
                            self?.parent.scannedCode = code
                        }
                        break
                    }
                }
            }
            
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)
            try? handler.perform([request])
        }
    }
}
