import React from 'react';

export default function LeaveActionDialog({
  open,
  isLeaving = false,
  isEnding = false,
  errorMessage = null,
  onCancel,
  onLeaveOnlyMe,
  onEndForEveryone,
}) {
  const isBusy = isLeaving || isEnding;
  const dialogRef = React.useRef(null);
  const leaveOnlyMeButtonRef = React.useRef(null);
  const previousFocusRef = React.useRef(null);

  React.useEffect(() => {
    if (!open) return undefined;

    previousFocusRef.current = document.activeElement;

    const focusTarget = () => {
      if (leaveOnlyMeButtonRef.current && !leaveOnlyMeButtonRef.current.disabled) {
        leaveOnlyMeButtonRef.current.focus();
        return;
      }

      if (dialogRef.current) {
        dialogRef.current.focus();
      }
    };

    focusTarget();

    const handleKeyDown = (event) => {
      if (event.key === 'Tab') {
        const dialogElement = dialogRef.current;
        if (!dialogElement) return;

        const focusableElements = Array.from(
          dialogElement.querySelectorAll(
            'button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])'
          )
        );

        if (focusableElements.length === 0) {
          event.preventDefault();
          dialogElement.focus();
          return;
        }

        const firstElement = focusableElements[0];
        const lastElement = focusableElements[focusableElements.length - 1];
        const activeElement = document.activeElement;

        if (event.shiftKey) {
          if (activeElement === firstElement || !dialogElement.contains(activeElement)) {
            event.preventDefault();
            lastElement.focus();
          }
          return;
        }

        if (activeElement === lastElement) {
          event.preventDefault();
          firstElement.focus();
        }
        return;
      }

      if (event.key === 'Escape' && !isBusy) {
        event.preventDefault();
        onCancel();
      }
    };

    document.addEventListener('keydown', handleKeyDown);
    return () => {
      document.removeEventListener('keydown', handleKeyDown);
      if (previousFocusRef.current && typeof previousFocusRef.current.focus === 'function') {
        previousFocusRef.current.focus();
      }
    };
  }, [open, isBusy, onCancel]);

  if (!open) {
    return null;
  }

  const handleBackdropClick = (event) => {
    if (event.target === event.currentTarget && !isBusy) {
      onCancel();
    }
  };

  return (
    <div
      className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/70 p-4"
      onClick={handleBackdropClick}
      role="presentation"
    >
      <div
        ref={dialogRef}
        className="w-full max-w-md bg-gray-800 border border-gray-700 rounded-2xl shadow-2xl p-5 sm:p-6 max-h-[calc(100vh-2rem)] overflow-y-auto"
        role="dialog"
        aria-modal="true"
        aria-labelledby="leave-action-dialog-title"
        aria-describedby="leave-action-dialog-description"
        tabIndex={-1}
      >
        <h2 id="leave-action-dialog-title" className="text-xl font-semibold text-white mb-2">
          Leave Room
        </h2>
        <p id="leave-action-dialog-description" className="text-gray-300 text-sm mb-4">
          Choose whether to leave only for yourself or end the call for everyone.
        </p>

        {errorMessage ? (
          <div className="mb-4 rounded-lg border border-red-500/40 bg-red-500/10 px-3 py-2 text-sm text-red-200">
            {errorMessage}
          </div>
        ) : null}

        <div className="grid grid-cols-1 gap-3">
          <button
            ref={leaveOnlyMeButtonRef}
            type="button"
            onClick={onLeaveOnlyMe}
            disabled={isBusy}
            className="h-12 px-4 rounded-lg bg-red-600 hover:bg-red-700 disabled:bg-red-800 disabled:cursor-not-allowed text-white font-medium transition-colors"
          >
            {isLeaving ? 'Leaving...' : 'Leave only me'}
          </button>

          <button
            type="button"
            onClick={onEndForEveryone}
            disabled={isBusy}
            className="h-12 px-4 rounded-lg bg-orange-600 hover:bg-orange-700 disabled:bg-orange-800 disabled:cursor-not-allowed text-white font-medium transition-colors"
          >
            {isEnding ? 'Ending...' : 'End for everyone'}
          </button>

          <button
            type="button"
            onClick={onCancel}
            disabled={isBusy}
            className="h-12 px-4 rounded-lg bg-gray-700 hover:bg-gray-600 disabled:bg-gray-800 disabled:cursor-not-allowed text-white font-medium transition-colors"
          >
            Cancel
          </button>
        </div>
      </div>
    </div>
  );
}
