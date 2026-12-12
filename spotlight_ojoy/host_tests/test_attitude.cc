#include "../main/attitude.h"
#include <cassert>
#include <iostream>
using namespace spotlight;
int main() {
  Attitude a;
  Gravity stored, stopped{0, 0, 0};
  int writes = 0;
  auto save = [&](Gravity z) {
    stored = z;
    ++writes;
    return true;
  };
  Gravity angled{0, .5f, .8660254f};
  assert(a.Sample(angled, stopped, save).roll == 30);
  a.Begin();
  for (int i = 0; i < 31; i++)
    a.Sample(angled, stopped, save);
  assert(writes == 0 && a.status == LevelStatus::Sampling);
  assert(a.Sample(angled, stopped, save).roll == 0 && writes == 1);
  Attitude restarted;
  restarted.Restore(stored);
  assert(restarted.Sample(angled, stopped, save).roll == 0);
  for (int i = 0; i < 45; i++)
    a.Sample({}, stopped, save);
  assert(a.Sample({}, stopped, save).roll == -30);
  a.Begin();
  a.Sample({}, stopped, save);
  a.Sample(angled, stopped, save);
  assert(a.status == LevelStatus::Moving && writes == 1);
  a.Begin();
  a.Sample({}, {4, 0, 0}, save);
  assert(a.status == LevelStatus::Moving);
  a.Begin();
  a.Missing();
  assert(a.status == LevelStatus::Missing);
  a.Begin();
  for (int i = 0; i < 32; i++)
    a.Sample({}, stopped, [](Gravity) { return false; });
  assert(a.status == LevelStatus::WriteFailed &&
         a.Sample({}, stopped, save).roll == -30);
  for (auto mount : {Gravity{1, 0, 0}, Gravity{0, 1, 0}, Gravity{0, 0, -1},
                     Gravity{.6f, .8f, 0}}) {
    a.Begin();
    for (int i = 0; i < 32; i++)
      a.Sample(mount, stopped, save);
    auto pose = a.Sample(mount, stopped, save);
    assert(pose.valid && pose.roll == 0 && pose.pitch == 0);
  }
  assert(!a.Sample(stopped, stopped, save).valid);
  std::cout << "ATTITUDE_TESTS_PASSED\n";
}
