import SwiftUI

enum ToolViewFactory {
    @MainActor
    static func view(for id: ToolID) -> AnyView {
        switch id {
        // Video
        case .recordScreen: return AnyView(RecordScreenTool())
        case .downloadVideo: return AnyView(DownloadVideoTool())
        case .compressVideo: return AnyView(CompressVideoTool())
        case .convertVideo: return AnyView(ConvertVideoTool())
        case .trimVideo: return AnyView(TrimTool(tool: .trimVideo, types: [.movie, .video], audioOnly: false))
        case .resizeVideo: return AnyView(ResizeVideoTool())
        case .cropRotateVideo: return AnyView(CropRotateVideoTool())
        case .changeSpeed: return AnyView(ChangeSpeedTool())
        case .mergeVideos: return AnyView(MergeVideosTool())
        case .muteVideo: return AnyView(MuteVideoTool())
        case .replaceAudio: return AnyView(ReplaceAudioTool())
        case .burnSubtitles: return AnyView(BurnSubtitlesTool())
        case .videoToGIF: return AnyView(VideoToGIFTool())
        case .extractFrames: return AnyView(ExtractFramesTool())
        case .mediaInfo: return AnyView(MediaInfoTool())
        // Audio
        case .recordAudio: return AnyView(RecordAudioTool())
        case .trimAudio: return AnyView(TrimTool(tool: .trimAudio, types: [.audio], audioOnly: true))
        case .cleanAudio: return AnyView(CleanAudioTool())
        case .extractAudio: return AnyView(ExtractAudioTool())
        case .convertAudio: return AnyView(ConvertAudioTool())
        // Images
        case .screenshot: return AnyView(ScreenshotTool())
        case .convertImages: return AnyView(ConvertImagesTool())
        case .compressImages: return AnyView(CompressImagesTool())
        case .resizeImages: return AnyView(ResizeImagesTool())
        case .rotateImages: return AnyView(RotateImagesTool())
        case .removeBackground: return AnyView(RemoveBackgroundTool())
        case .removeMetadata: return AnyView(RemoveMetadataTool())
        case .beautifyScreenshot: return AnyView(BeautifyScreenshotTool())
        case .annotateScreenshot: return AnyView(AnnotateScreenshotTool())
        case .redactImage: return AnyView(RedactImageTool())
        case .blurFaces: return AnyView(BlurFacesTool())
        case .colorPicker: return AnyView(ColorPickerTool())
        case .watermark: return AnyView(WatermarkTool())
        // PDF & Docs
        case .mergePDFs: return AnyView(MergePDFsTool())
        case .splitPDF: return AnyView(SplitPDFTool())
        case .organizePDF: return AnyView(OrganizePDFTool())
        case .deletePages: return AnyView(DeletePagesTool())
        case .extractPages: return AnyView(ExtractPagesTool())
        case .compressPDF: return AnyView(CompressPDFTool())
        case .signPDF: return AnyView(SignPDFTool())
        case .addPassword: return AnyView(AddPasswordTool())
        case .removePassword: return AnyView(RemovePasswordTool())
        case .imagesToPDF: return AnyView(ImagesToPDFTool())
        case .pdfToImages: return AnyView(PDFToImagesTool())
        case .cropPDF: return AnyView(CropPDFTool())
        case .searchablePDF: return AnyView(SearchablePDFTool())
        case .redactPDF: return AnyView(RedactPDFTool())
        case .markdownToPDF: return AnyView(MarkdownToPDFTool())
        case .webToPDF: return AnyView(WebToPDFTool())
        case .wordToPDF: return AnyView(WordToPDFTool())
        // AI
        case .transcribe: return AnyView(TranscribeTool())
        case .dictation: return AnyView(DictationTool())
        case .extractText: return AnyView(ExtractTextTool())
        case .summarize: return AnyView(SummarizeTool())
        case .translate: return AnyView(TranslateTool())
        case .searchFiles: return AnyView(SearchFilesTool())
        // Text
        case .captureText: return AnyView(CaptureTextTool())
        case .textToSpeech: return AnyView(TextToSpeechTool())
        case .wordCounter: return AnyView(WordCounterTool())
        case .caseConverter: return AnyView(CaseConverterTool())
        // Files
        case .batchRename: return AnyView(BatchRenameTool())
        case .qrCode: return AnyView(QRCodeTool())
        case .zipUnzip: return AnyView(ZipUnzipTool())
        case .findDuplicates: return AnyView(FindDuplicatesTool())
        // Mac
        case .keepAwake: return AnyView(KeepAwakeTool())
        case .clipboardHistory: return AnyView(ClipboardHistoryTool())
        case .batteryHealth: return AnyView(BatteryHealthTool())
        case .networkSpeed: return AnyView(NetworkSpeedTool())
        case .diskSpeed: return AnyView(DiskSpeedTool())
        case .wifiPassword: return AnyView(WifiPasswordTool())
        case .ejectDisks: return AnyView(EjectDisksTool())
        case .presentationMode: return AnyView(PresentationModeTool())
        }
    }
}
