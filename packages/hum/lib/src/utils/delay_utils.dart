/// Returns the smallest power of two greater than or equal to [n].
///
/// For `n <= 1`, returns `1`.
int nextPow2(int n) {
  int size = 1;

  while (size < n) {
    size <<= 1;
  }

  return size;
}
