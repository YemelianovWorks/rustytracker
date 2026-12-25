import Std

namespace TrackerWav

/-- Independent RIFF contract: the stored chunk size includes 36 bytes of overhead;
the entire file includes 44 bytes. Frame counts and results are mathematical naturals. -/
def wavBytes (frames : Nat) : Option Nat :=
  if 4 * frames + 36 ≤ 2 ^ 32 - 1 then some (4 * frames + 44) else none

end TrackerWav
