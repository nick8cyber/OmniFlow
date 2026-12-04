import Foundation

/// SentencePiece detokenizer for GigaAM-v4 E2E RNN-T (`tokens.json`, 1024 pieces).
struct GigaAMTokenizer {
    let pieces: [String]

    init(pieces: [String]) throws {
        guard pieces.count == GigaAMModelCatalog.vocabSize else {
            throw TranscriptionError.localModelInvalid(
                "expected \(GigaAMModelCatalog.vocabSize) tokens, got \(pieces.count)"
            )
        }
        self.pieces = pieces
    }

    init(contentsOf url: URL) throws {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw TranscriptionError.localModelInvalid("could not read tokens.json")
        }
        let decoded: [String]
        do {
            decoded = try JSONDecoder().decode([String].self, from: data)
        } catch {
            throw TranscriptionError.localModelInvalid("tokens.json is malformed")
        }
        try self.init(pieces: decoded)
    }

    func decode(_ tokenIDs: [Int]) -> String {
        var joined = ""
        for id in tokenIDs {
            // Skip `<unk>` (id 0) and any out-of-vocabulary / blank index.
            guard id >= 1 && id < pieces.count else { continue }
            joined.append(pieces[id])
        }
        return joined
            .replacingOccurrences(of: "\u{2581}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
