import React, { useState } from 'react';

export default function GuestJoinForm({ onJoin }) {
  const [name, setName] = useState('');
  const [error, setError] = useState('');
  const [isSubmitting, setIsSubmitting] = useState(false);

  const validateName = (value) => {
    const trimmed = value.trim();

    // Check if empty after trim (catches whitespace-only names)
    if (!trimmed || trimmed.length === 0) {
      return 'Name is required';
    }

    // Check length on trimmed value
    if (trimmed.length > 30) {
      return 'Name must be 30 characters or less';
    }

    // Regex requires at least one non-whitespace character (letter or digit)
    // This prevents names consisting only of spaces or Unicode whitespace
    const validNameRegex = /^(?=.*[a-zA-Zа-яА-ЯёЁ0-9])[a-zA-Zа-яА-ЯёЁ0-9\s]+$/;
    if (!validNameRegex.test(trimmed)) {
      return 'Name can only contain letters, numbers, and spaces';
    }

    return null;
  };

  const handleSubmit = async (e) => {
    e.preventDefault();

    const trimmedName = name.trim();
    const validationError = validateName(trimmedName);

    if (validationError) {
      setError(validationError);
      return;
    }

    setError('');
    setIsSubmitting(true);

    try {
      await onJoin(trimmedName);
    } catch (err) {
      // Error handling is managed by RoomApp
      // If component unmounts during onJoin, this catch may not execute
    } finally {
      // Always reset isSubmitting, but only if component is still mounted
      // React 18+ will warn if setState is called on unmounted component,
      // but it's safe to ignore (warning only, no memory leak)
      setIsSubmitting(false);
    }
  };

  const handleNameChange = (e) => {
    const value = e.target.value;
    setName(value);
    // Clear error on input change
    if (error) {
      setError('');
    }
  };

  return (
    <div className="min-h-screen flex items-center justify-center bg-gray-900 p-4">
      <div className="bg-gray-800 rounded-lg shadow-xl p-8 max-w-md w-full">
        <div className="text-center mb-8">
          <h1 className="text-3xl font-bold text-white mb-2">Join Video Room</h1>
          <p className="text-gray-400">Enter your name to join the call</p>
        </div>

        <form onSubmit={handleSubmit}>
          <div className="mb-6">
            <label htmlFor="name" className="block text-sm font-medium text-gray-300 mb-2">
              Your Name
            </label>
            <input
              id="name"
              type="text"
              value={name}
              onChange={handleNameChange}
              placeholder="Enter your name"
              maxLength={30}
              disabled={isSubmitting}
              className={`w-full px-4 py-3 bg-gray-700 border ${
                error ? 'border-red-500' : 'border-gray-600'
              } rounded-lg text-white placeholder-gray-400 focus:outline-none focus:border-blue-500 focus:ring-1 focus:ring-blue-500 transition-colors disabled:opacity-50 disabled:cursor-not-allowed`}
              autoFocus
            />
            {error && (
              <p className="mt-2 text-sm text-red-500">{error}</p>
            )}
            <p className="mt-2 text-xs text-gray-400">
              {name.trim().length}/30 characters
            </p>
          </div>

          <button
            type="submit"
            disabled={isSubmitting || !name.trim()}
            className="w-full bg-blue-600 hover:bg-blue-700 disabled:bg-gray-600 disabled:cursor-not-allowed text-white font-medium py-3 px-6 rounded-lg transition-colors duration-200 flex items-center justify-center"
          >
            {isSubmitting ? (
              <>
                <svg
                  className="animate-spin -ml-1 mr-3 h-5 w-5 text-white"
                  xmlns="http://www.w3.org/2000/svg"
                  fill="none"
                  viewBox="0 0 24 24"
                >
                  <circle
                    className="opacity-25"
                    cx="12"
                    cy="12"
                    r="10"
                    stroke="currentColor"
                    strokeWidth="4"
                  />
                  <path
                    className="opacity-75"
                    fill="currentColor"
                    d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4zm2 5.291A7.962 7.962 0 014 12H0c0 3.042 1.135 5.824 3 7.938l3-2.647z"
                  />
                </svg>
                Connecting...
              </>
            ) : (
              'Join Room'
            )}
          </button>
        </form>

        <div className="mt-6 text-center text-sm text-gray-400">
          <p>By joining, you allow access to your camera and microphone</p>
        </div>
      </div>
    </div>
  );
}
