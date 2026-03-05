import unittest

from agent.stt_buffer import SttBuffer


class SttBufferTest(unittest.TestCase):
    def test_append_and_get_transcript(self) -> None:
        buffer = SttBuffer()
        buffer.append(" Hello ", speaker="host_1")
        buffer.append("How are you?", speaker="guest_2")

        transcript = buffer.get_transcript()

        self.assertIn("[host_1]: Hello", transcript)
        self.assertIn("[guest_2]: How are you?", transcript)

    def test_append_ignores_empty_text(self) -> None:
        buffer = SttBuffer()
        buffer.append("   ", speaker="host_1")

        self.assertTrue(buffer.is_empty())

    def test_get_transcript_truncates_with_marker(self) -> None:
        buffer = SttBuffer()
        buffer.append("A" * 80, speaker="speaker_1")
        buffer.append("B" * 80, speaker="speaker_2")

        truncated = buffer.get_transcript(max_chars=60)

        self.assertTrue(truncated.startswith("[...transcript truncated...]\n"))
        self.assertIn("B" * 40, truncated)
        self.assertNotEqual(truncated, buffer.get_transcript())

    def test_is_empty_changes_after_append(self) -> None:
        buffer = SttBuffer()
        self.assertTrue(buffer.is_empty())

        buffer.append("segment", speaker="host_1")
        self.assertFalse(buffer.is_empty())


if __name__ == "__main__":
    unittest.main()
