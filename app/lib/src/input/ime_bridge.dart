/// Local IME composition state. Composition text is visible only on this
/// device; only committed Unicode text ever crosses the protocol, through
/// the input controller's generation check.
final class ImeBridge {
    String _composition = '';
    String? _committed;
    int _generation = 0;

    bool get composing => _composition.isNotEmpty;

    String get composition => _composition;

    /// Generation this bridge last interacted with the controller under.
    /// A commit produced under an older generation is discarded.
    int get generation => _generation;

    void updateComposition(String text) {
        _composition = text;
    }

    /// Commits final text: stores it for the controller to flush and clears
    /// the visible composition.
    String commit(String text) {
        _composition = '';
        _committed = text;
        return text;
    }

    /// Cancels the composition without committing anything.
    void cancelComposition() {
        _composition = '';
        _committed = null;
    }

    /// Consumes the pending committed text, if any.
    String? takeCommitted() {
        final text = _committed;
        _committed = null;
        return text;
    }

    void attachGeneration(int generation) {
        _generation = generation;
    }

    void discard() {
        _composition = '';
        _committed = null;
    }
}
