#include "../main/talk_request.h"
#include <cassert>
#include <cstdio>
int main() {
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
  std::puts("TALK_REQUEST_TESTS_PASSED");
}
