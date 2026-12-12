#include "../main/talk_request.h"
#include "../main/conversation_gate.h"
#include <cassert>
#include <cstdio>
int main() {
  using Gate = spotlight::ConversationGate;
  Gate gate;
  gate.Reset(0);
  for (int i = 0; i < 1000; ++i)
    assert(gate.Feed(i * 30000, i == 50 ? 2300 : 25) == Gate::Wait);
  assert(gate.Feed(30000000, 0) == Gate::Exit);
  gate.Reset(0);
  assert(gate.Feed(29890000, 1000) == Gate::Wait);
  assert(gate.Feed(29920000, 1000) == Gate::Wait);
  assert(gate.Feed(29950000, 1000) == Gate::Start);
  assert(gate.Feed(30010000, 2100) == Gate::Stream);
  assert(gate.Feed(30640000, 30) == Gate::Stream);
  assert(gate.Feed(30670000, 30) == Gate::Stop);
  gate.Reset(40000000);
  assert(gate.Feed(69999999, 10) == Gate::Wait);
  assert(gate.Feed(70000000, 10) == Gate::Exit);
  spotlight::TalkRequest request;
  const auto a = request.Press();
  assert(request.Held(a));
  request.Release();
  assert(!request.Held(request.Get()));
  assert(request.Generation(a) == request.Generation(request.Get()));
  const auto b = request.Press();
  assert(request.Generation(b) != request.Generation(a));
  request.Cancel();
  assert(request.Cancelled(request.Get()));
  request.Release();
  assert(request.Cancelled(request.Get()));
  const auto c = request.Press();
  assert(request.Held(c) && !request.Cancelled(c));
  request.Release(); // A tap released before the audio task sees it stays
                     // released.
  assert(!request.Held(request.Get()));
  spotlight::VoiceSession session;
  session.Open(10);
  assert(session.Hello(10, "server-a"));
  const auto first = request.Press();
  const auto turn = request.Generation(first);
  assert(session.Accepts(10, "server-a", turn, request));
  request.Release();
  assert(session.Accepts(10, "server-a", turn, request));
  const auto second = request.Press();
  assert(!session.Accepts(10, "server-a", turn, request));
  assert(!request.ReleaseIf(
      turn)); // Old recording_stop cannot release a new hold.
  assert(request.Held(request.Get()));
  session.Open(11);
  assert(session.Hello(11, "server-b"));
  assert(!session.Accepts(10, "server-a", request.Generation(second), request));
  assert(!session.Accepts(11, "server-a", request.Generation(second), request));
  assert(session.Accepts(11, "server-b", request.Generation(second), request));
  request.Cancel();
  assert(!session.Accepts(11, "server-b", request.Generation(second), request));
  request.ResetLink();
  session.Close();
  assert(!request.Cancelled(request.Get()) && !request.Held(request.Get()));
  assert(!session.Accepts(11, "server-b", request.Generation(second), request));
  session.Open(12);
  assert(!session.Hello(11, "server-b"));
  assert(session.Hello(12, "server-c"));
  assert(!request.AcceptsTurn(request.Generation(second)));
  auto third = request.Press();
  assert(session.Accepts(12, "server-c", request.Generation(third), request));
  spotlight::VoiceRetry retry;
  int64_t now = 100000;
  for (int seconds : {1, 2, 4, 8, 8}) {
    assert(retry.Due(now));
    retry.Attempt(now);
    now += seconds * 1000000;
    assert(!retry.Due(now - 1));
  }
  retry.Ready();
  assert(retry.Due(now - 1));
  retry.Attempt(now);
  assert(retry.Due(now + 1000000));
  std::puts("TALK_REQUEST_TESTS_PASSED");
}
