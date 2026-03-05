import asyncio
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch

from agent import summary as summary_module


class FakeCompletions:
    def __init__(self, content):
        self.content = content
        self.calls = []

    async def create(self, **kwargs):
        self.calls.append(kwargs)
        return SimpleNamespace(
            choices=[SimpleNamespace(message=SimpleNamespace(content=self.content))]
        )


class FakeOpenAIClient:
    def __init__(self, content):
        self.chat = SimpleNamespace(completions=FakeCompletions(content))


class GenerateSummaryTest(unittest.TestCase):
    def run_async(self, coro):
        loop = asyncio.new_event_loop()
        try:
            asyncio.set_event_loop(loop)
            return loop.run_until_complete(coro)
        finally:
            asyncio.set_event_loop(None)
            loop.close()

    def test_generate_summary_returns_text_and_uses_expected_openai_params(self):
        fake_client = FakeOpenAIClient("  Summary result  ")
        transcript = "[host]: We decided to ship this week."

        with patch("agent.summary._get_openai_client", return_value=fake_client):
            summary = self.run_async(summary_module.generate_summary(transcript))

        self.assertEqual(summary, "Summary result")
        self.assertEqual(len(fake_client.chat.completions.calls), 1)
        call = fake_client.chat.completions.calls[0]
        self.assertEqual(call["model"], summary_module.SUMMARY_MODEL)
        self.assertEqual(call["temperature"], summary_module.SUMMARY_TEMPERATURE)
        self.assertEqual(call["max_tokens"], summary_module.SUMMARY_MAX_TOKENS)
        self.assertEqual(call["messages"][0]["role"], "system")
        self.assertEqual(
            call["messages"][0]["content"],
            summary_module.SUMMARY_SYSTEM_PROMPT,
        )
        self.assertEqual(call["messages"][1], {"role": "user", "content": transcript})

    def test_generate_summary_returns_none_for_empty_transcript(self):
        mock_get_client = Mock()

        with patch("agent.summary._get_openai_client", mock_get_client):
            summary = self.run_async(summary_module.generate_summary("   "))

        self.assertIsNone(summary)
        mock_get_client.assert_not_called()


if __name__ == "__main__":
    unittest.main()
