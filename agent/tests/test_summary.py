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


class GenerateSummaryTest(unittest.IsolatedAsyncioTestCase):
    async def test_generate_summary_returns_text_and_uses_expected_openai_params(self):
        fake_client = FakeOpenAIClient("  Summary result  ")
        transcript = "[host]: We decided to ship this week."

        with patch("agent.summary._get_openai_client", return_value=fake_client):
            summary = await summary_module.generate_summary(transcript)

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

    async def test_generate_summary_returns_none_for_empty_transcript(self):
        mock_get_client = Mock()

        with patch("agent.summary._get_openai_client", mock_get_client):
            summary = await summary_module.generate_summary("   ")

        self.assertIsNone(summary)
        mock_get_client.assert_not_called()

    async def test_generate_summary_retries_on_failure(self):
        call_count = 0
        sleep_calls = []

        class RetryCompletions:
            async def create(self, **kwargs):
                nonlocal call_count
                call_count += 1
                if call_count < 3:
                    raise RuntimeError("API error")
                return SimpleNamespace(
                    choices=[SimpleNamespace(message=SimpleNamespace(content="Retry success"))]
                )

        fake_client = SimpleNamespace(
            chat=SimpleNamespace(completions=RetryCompletions())
        )

        async def tracking_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.summary._get_openai_client", return_value=fake_client):
            with patch("agent.summary.asyncio.sleep", new=tracking_sleep):
                summary = await summary_module.generate_summary("[host]: test")

        self.assertEqual(summary, "Retry success")
        self.assertEqual(call_count, 3)
        self.assertEqual(sleep_calls, [1, 2])

    async def test_generate_summary_returns_none_after_all_retries_exhausted(self):
        sleep_calls = []

        class FailCompletions:
            async def create(self, **kwargs):
                raise RuntimeError("Permanent API error")

        fake_client = SimpleNamespace(
            chat=SimpleNamespace(completions=FailCompletions())
        )

        async def tracking_sleep(delay):
            sleep_calls.append(delay)

        with patch("agent.summary._get_openai_client", return_value=fake_client):
            with patch("agent.summary.asyncio.sleep", new=tracking_sleep):
                summary = await summary_module.generate_summary("[host]: test")

        self.assertIsNone(summary)
        self.assertEqual(sleep_calls, [1, 2])

    async def test_generate_summary_returns_none_for_empty_choices(self):
        class EmptyChoicesCompletions:
            async def create(self, **kwargs):
                return SimpleNamespace(choices=[])

        fake_client = SimpleNamespace(
            chat=SimpleNamespace(completions=EmptyChoicesCompletions())
        )

        with patch("agent.summary._get_openai_client", return_value=fake_client):
            summary = await summary_module.generate_summary("[host]: test")

        self.assertIsNone(summary)

    async def test_generate_summary_returns_none_for_none_content(self):
        class NoneContentCompletions:
            async def create(self, **kwargs):
                return SimpleNamespace(
                    choices=[SimpleNamespace(message=SimpleNamespace(content=None))]
                )

        fake_client = SimpleNamespace(
            chat=SimpleNamespace(completions=NoneContentCompletions())
        )

        with patch("agent.summary._get_openai_client", return_value=fake_client):
            summary = await summary_module.generate_summary("[host]: test")

        self.assertIsNone(summary)



if __name__ == "__main__":
    unittest.main()
