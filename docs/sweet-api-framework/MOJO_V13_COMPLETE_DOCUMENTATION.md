# Mojo v1.3 Complete Documentation
## Performance Features & Best Practices Guide

---

## Table of Contents

1. [Language Overview](#language-overview)
2. [Getting Started - Conway's Game of Life](#getting-started---conways-game-of-life)
3. [Core Language Features](#core-language-features)
4. [Ownership System (Performance Critical)](#ownership-system-performance-critical)
5. [Compile-Time Metaprogramming](#compile-time-metaprogramming)
6. [Traits & Polymorphism](#traits--polymorphism)
7. [SIMD & Vectorization](#simd--vectorization)
8. [Functions & Argument Conventions](#functions--argument-conventions)
9. [Structs & Types](#structs--types)
10. [Memory Management](#memory-management)
11. [Python Integration](#python-integration)
12. [Quick Reference Cheat Sheets](#quick-reference-cheat-sheets)

---

## Language Overview

Mojo combines Python-like syntax with systems-level performance. Key innovations:

- **Static type checking** - Catch errors at compile time
- **Ownership system** - Memory safety without garbage collection
- **Compile-time metaprogramming** - Same language for compile-time and runtime
- **SIMD-first design** - Vector operations built into the type system
- **Hardware abstraction** - Target CPUs, GPUs, TPUs via MLIR

### Version Info
- **Version**: 1.3.0
- **License**: Apache 2.0 with LLVM exceptions
- **Status**: Open source, semantic versioning for stable APIs

---

## Getting Started - Conway's Game of Life

A complete tutorial building a simulation to learn Mojo fundamentals.

### Basic Structure

```mojo
def main():
    var count: Int = 64
    var num_cols: Int = 8
    var glider_grid = List[Int](length=count, fill=0)
    
    # Convert (x, y) coordinates to a linear index
    var to_index = lambda (x: Int, y: Int) -> Int: y * num_cols + x
    
    # Set up the grid
    for coord in [(0, 1), (1, 2), (2, 0), (2, 1), (2, 2)]:
        glider_grid[to_index(coord[0], coord[1])] = 1
```

### Key Takeaways

1. **`var` bindings** are mutable by default
2. **Lambda expressions** define single-expression local functions
3. **Comprehensions** are shorthand for creating collections

### Compile-Time Constants

```mojo
comptime count: Int = 64
comptime num_cols: Int = 8

comptime to_index = lambda (x: Int, y: Int) -> Int: (
    y * num_cols + x
)
```

**Performance Impact**: `comptime` declarations are evaluated before code runs, enabling compiler optimization.

### Parameterized Structs

```mojo
struct Grid[num_cols: Int, num_rows: Int]:
    var cells: List[Int]
    var next_cells: List[Int]
    var count: Int
    
    def __init__(out self):
        self.count = Self.num_cols * Self.num_rows
        self.cells = List[Int](length=self.count, fill=0)
        self.next_cells = List[Int](length=self.count, fill=0)
```

**Key Distinction**:
- `Self.num_cols` - Compile-time parameter (type-level)
- `self.cells` - Runtime field (instance-level)

### Transfer Operator for Performance

```mojo
@staticmethod
def random_grid(clumps: Int = 2) -> Self:
    var grid = Self()
    # ... populate grid ...
    return grid^  # Transfer ownership, avoid copy
```

The `^` sigil transfers ownership instead of copying, avoiding time and memory costs.

---

## Core Language Features

### Variables

```mojo
var x = 10           # Type inferred as Int
var y: Int = 20      # Explicit type
var sum: Int         # Declare without initialization
sum = x + y
```

**Static Typing**: Types are set at compile time and cannot change.

### Control Flow

```mojo
# Conditional
if x > 0:
    print("positive")
elif x == 0:
    print("zero")
else:
    print("negative")

# Pattern matching
match x:
    case 2:
        print("is exactly two")
    case _ if x.is_power_of_two():
        print("power of two")
    case _:
        print("not power of two")

# Guard statements (early exit)
guard case .some(value) = maybe_value else:
    return
```

### Loops

```mojo
for i in range(5):    # 0 1 2 3 4
    print(i)

for item in [10, 20, 30]:
    if item == 20:
        continue
    if item == 30:
        break
    print(item)

while n > 0:
    print(n)
    n -= 1
```

### Functions

```mojo
def greet(name: String) -> String:
    return "Hello, " + name + "!"

def risky() raises:    # Marked as raising
    raise Error("boom")

def with_default(name: String = "world"):
    print(name)
```

### Closures & Lambdas

```mojo
var c = 10

# Closure with capture list
def add_c(a: Int) {imm c} -> Int:
    return a + c

# Lambda expression
var anon = lambda (a: Int) {imm c} -> Int: a + c
```

---

## Ownership System (Performance Critical)

The ownership system prevents memory errors at compile time.

### Core Rules

1. **Unique ownership** - Every value has only one owner at a time
2. **ASAP destruction** - Values destroyed at last use
3. **Lifetime extension** - References extend the lifetime of their target

### Transfer Operator (^)

```mojo
def show_transfer():
    var list: List = [1, 2, 3]
    var list2 = list^      # Transfer ownership
    print(list2)           # [1, 2, 3]
    # print(list)          # Error: use of uninitialized value
```

**Performance Impact**: Transfer avoids copying data - O(1) instead of O(n).

### Copy Semantics

```mojo
# Explicit copy
var list2 = list1.copy()

# Implicit copy (only for ImplicitlyCopyable types like Int, Bool)
var y = x  # Int copies implicitly
```

### Argument Conventions

| Convention | Receiver Gets | After Call |
|------------|---------------|------------|
| `imm` (default) | Immutable reference | Unchanged |
| `mut` | Mutable reference | May change |
| `var` | Owned value | Uninitialized (if transferred) |
| `ref` | Reference with caller's mutability | Depends |
| `out` | Uninitialized slot | Initialized |
| `deinit` | Owned value (consumed) | Consumed |

```mojo
# Immutable reference (default, efficient)
def view(items: List[Int]):
    print(items)

# Mutable reference
def modify(mut items: List[Int]):
    items.append(1)

# Take ownership
def consume(var items: List[Int]):
    # Items destroyed at end of function
```

### Mutable Argument Exclusivity

Mojo prevents aliasing bugs at compile time:

```mojo
def shift_right(mut dst: List[Int], src: List[Int]):
    for i in range(len(src) - 1):
        dst[i + 1] = src[i]

# Error: aliasing values
shift_right(values, values)

# Fix: pass a copy
shift_right(values, values.copy())
```

### References and Origins

```mojo
var list: List = [1, 2, 3]
ref item = list[0]    # Reference, not copy
item += 1             # Updates original list
```

Origins track ownership at compile time, enabling safe references.

---

## Compile-Time Metaprogramming

Mojo uses the same language for compile-time and runtime code.

### comptime Keyword

```mojo
# Compile-time constant
comptime PI = 3.14159

# Compile-time loop (fully unrolled)
comptime for i in range(4):
    process[i]()

# Compile-time conditional
comptime if is_nvidia_gpu():
    use_nvidia()
else:
    use_fallback()
```

### Parameters vs Arguments

```mojo
# Parameters: compile-time [square brackets]
# Arguments: runtime (parentheses)

def repeat[count: Int](msg: String):
    comptime for i in range(count):  # Unrolled at compile time
        print(msg)

repeat[3]("Hello")  # Specify parameter
```

### where Clauses

```mojo
def batch_size[size: Int]() -> Int 
    where size > 0 else "size must be positive":
    return size

# batch_size[0]()  # Error: size must be positive
```

### Type Inference

```mojo
# Some[Trait] infers type from argument
def describe(value: Some[Writable]):
    print(value)

# _ hole for unbound parameter
def count_items(items: List[_]) -> Int:
    return len(items)
```

### Conditional Availability

```mojo
struct Buffer[T: Copyable, n: Int](
    Writable where conforms_to(T, Writable),
):
    # Method only available when n > 0
    def first(self) -> Self.T where Self.n > 0:
        ...
```

### Run Code at Compile Time

```mojo
def slow_calc() -> Float64:
    ...  # expensive calculation

comptime FACTOR = slow_calc()  # Compute once at compile time
```

### Query Target Hardware

```mojo
from std.sys.info import simd_width_of, size_of, align_of

comptime w = simd_width_of[DType.float32]()  # Lanes per register
comptime s = size_of[MyStruct]()              # Struct size
```

---

## Traits & Polymorphism

Traits define contracts for type behavior.

### Defining Traits

```mojo
trait DeflectionSensing:
    def fetch_reading(self) -> Float64:
        ...
    
    comptime absolute_tolerance: Float64 = 0.05
    
    def within_tolerance(self) -> Bool:
        return abs(self.fetch_reading()) <= Self.absolute_tolerance
```

### Conforming to Traits

```mojo
@fieldwise_init
struct CapacitiveSensor(Copyable, DeflectionSensing):
    def fetch_reading(self) -> Float64:
        return 21.5
```

### Parameterized Functions with Traits

```mojo
def averaged_poll[SensorType: DeflectionSensing, //](
    sensor: SensorType, samples: Int
) -> Float64:
    var total: Float64 = 0.0
    for _ in range(samples):
        total += sensor.fetch_reading()
    return total / Float64(samples)

# Or with Some[] shorthand
def poll(sensor: Some[DeflectionSensing], samples: Int) -> Float64:
    ...
```

### Trait Combinations

```mojo
def poll_and_log[T: DeflectionSensing & Loggable](sensor: T):
    print(sensor.fetch_reading())
    sensor.log("Polling sensor")

# Reusable composition
comptime SensorLike = DeflectionSensing & Loggable
```

### Key Standard Library Traits

#### Lifecycle Traits

| Trait | Description |
|-------|-------------|
| `AnyType` | Root trait; every type conforms |
| `Deinitable` | Has a destructor |
| `Movable` | Can be relocated to new storage |
| `Copyable` | Can be explicitly copied |
| `ImplicitlyCopyable` | Copies can be inserted implicitly |
| `TrivialRegisterPassable` | Copyable by moving bits |

#### Comparison Traits

| Trait | Operators |
|-------|-----------|
| `Equatable` | `==`, `!=` |
| `Comparable` | `<`, `>`, `<=`, `>=` |
| `Hashable` | Hash for Dict/Set keys |

#### Format Traits

| Trait | Use |
|-------|-----|
| `Writable` | Format as text, works with `print()` |
| `Stringable` | Convert to String |

### Conditional Conformance

```mojo
# Only conforms when T does
struct Box[T: AnyType](Hashable where conforms_to(T, Hashable)):
    ...
```

### Opting Out

```mojo
struct Handle(not Movable): ...  # Pinned in place

struct Lease(not Deinitable else "call 'release()'"):
    def release(deinit self): ...  # The only way to end
```

---

## SIMD & Vectorization

SIMD (Single Instruction, Multiple Data) is built into Mojo's type system.

### Basic SIMD Types

```mojo
# SIMD vector type
struct SIMD[dtype: DType, length: SIMDLength]

# Scalar is 1-lane SIMD
SIMD[DType.float32, 1] == Scalar[DType.float32]

# Common numeric types are SIMD under the hood
Float32 == Scalar[DType.float32]
Int == SIMD[DType.int64, 1]  # Machine-width
```

### Creating SIMD Values

```mojo
# Splat one value to all lanes
var v = SIMD[DType.float32, 4](1.0)  # [1.0, 1.0, 1.0, 1.0]

# Per-lane initialization
var v = SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0)
```

### SIMD Operations

```mojo
var a = SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0)
var b = SIMD[DType.float32, 4](5.0, 6.0, 7.0, 8.0)

# Element-wise operations
var sum = a + b           # [6, 8, 10, 12]
var product = a * b       # [5, 12, 21, 32]
var max_val = max(a, b)   # [5, 6, 7, 8]

# Reductions
var total = a.sum()       # 10.0
var max_elem = a.max()    # 4.0
var min_elem = a.min()    # 1.0
```

### Type Casting

```mojo
# Convert between dtypes
var f64 = SIMD[DType.float64, 4](1.5, 2.5, 3.5, 4.5)
var i32 = f64.cast[DType.int32]()  # [1, 2, 3, 4]

# Bit reinterpretation
from std.memory import bitcast
var u32 = bitcast[.uint32](f32)
```

### DType Options

| Category | DTypes |
|----------|--------|
| Signed int | `int8`, `int16`, `int32`, `int64` |
| Unsigned int | `uint8`, `uint16`, `uint32`, `uint64` |
| Float | `float16`, `float32`, `float64` |
| Other | `bool` |

### Query SIMD Width

```mojo
from std.sys.info import simd_width_of

comptime width = simd_width_of[DType.float32]()
```

---

## Functions & Argument Conventions

### Full Function Syntax

```mojo
def name[parameter-list](argument-list) effects -> ReturnType where constraint:
    body
```

### Parameters (Compile-Time)

```mojo
def repeat[count: Int = 2](text: String) -> String:
    var result = ""
    for _ in range(count):
        result += text
    return result

repeat("ab")       # count=2 (default)
repeat[3]("ab")    # count=3
```

### Markers

```mojo
# Infer-only (//): Can't pass by position
def log_value[T: Writable, //](value: T):
    print(value)
log_value(5500)  # T inferred

# Positional-only (/): Can't use keywords
def ratio(numerator: Int, denominator: Int, /) -> Int:
    return numerator // denominator
ratio(10, 3)  # OK

# Keyword-only (*): Must use keywords
def connect(host: String, *, retries: Int):
    ...
connect("db", retries=3)  # OK
```

### Variadic Arguments

```mojo
# Homogeneous variadic
def total(*amounts: Int) -> Int:
    var sum = 0
    for amount in amounts:
        sum += amount
    return sum

# Heterogeneous variadic (type pack)
def show_all[*Ts: Writable](*fields: *Ts):
    comptime for index in range(fields.__len__()):
        print(fields[index])

# Keyword variadic
def count_options(var **options: Int) -> Int:
    return len(options)
```

### Effects

```mojo
# Raises any error
def parse_port(text: String) raises -> Int:
    ...

# Raises specific error type
def parse_port(text: String) raises ParseError -> Int:
    raise ParseError(position=0)

# C calling convention
def add_c(lhs: Int32, rhs: Int32) abi(.c) -> Int32:
    return lhs + rhs
```

### Function Types

```mojo
# Thin function pointer (no captures)
var op: def(Int) thin -> Int = square

# Bounded callable type
def apply_twice(step: Some[def(Int) -> Int], start: Int) -> Int:
    return step(step(start))
```

### Callable Structs

```mojo
@fieldwise_init
struct Scale:
    var factor: Int
    def __call__(self, value: Int) -> Int:
        return value * self.factor

var triple = Scale(3)
print(triple(14))  # 42
```

### Special Methods

| Method | Signature | Can Raise? |
|--------|-----------|------------|
| Initializer | `def __init__(out self, ...)` | Yes |
| Copy initializer | `def __init__(out self, *, copy: Self)` | No |
| Move initializer | `def __init__(out self, *, deinit move: Self)` | No |
| Deinitializer | `def __deinit__(deinit self)` | No |

---

## Structs & Types

### Basic Struct

```mojo
@fieldwise_init
struct Point:
    var x: Int
    var y: Int
    
    def get_sum(self) -> Int:
        return self.x + self.y
```

### Mutating Methods

```mojo
struct Counter:
    var n: Int
    
    def __init__(out self):
        self.n = 0
    
    def bump(mut self):
        self.n += 1
```

### Static Methods

```mojo
struct Logger:
    @staticmethod
    def log_info(message: String):
        print("Info:", message)

Logger.log_info("Hello")  # Call on type
```

### Parameterized Structs

```mojo
struct Matrix[dtype: DType, rows: Int, cols: Int]:
    var data: Array[dtype, rows * cols]
```

### Enums

```mojo
enum Level:
    case debug
    case info
    case error

match level:
    case .debug | .info:
        print("verbose")
    case .error:
        print("alert")
```

### Unions

```mojo
union Frame(Writable):
    case data(List[Byte])
    case ack(Int)
    case close()

match frame:
    case .data(bytes):
        print(len(bytes))
    case .ack(seq):
        print("ack", seq)
    case .close():
        print("closed")
```

---

## Memory Management

### Collections

#### Array (Fixed-Size)

```mojo
# Inline storage, no heap
var a: Array[Int, 3] = [1, 2, 3]

# Fill constructor
var a = Array[Int, 1024](fill=0)

# Pass to C
a.unsafe_ptr()  # -> Pointer[T]
```

#### List (Growable)

```mojo
var xs: List[Int] = [1, 2, 3]
xs.append(4)
print(xs[0])     # 1
print(len(xs))   # 4

# From iterator
List(range(10))
```

#### Dict (Hash Map)

```mojo
var d: Dict[String, Int] = {"a": 1, "b": 2}
d["c"] = 3
print(d.get("a", 0))  # 1 (default if missing)
```

### Non-Owning Views

```mojo
# Span: view into contiguous elements
var data: List[String] = ["a", "b", "c", "d", "e"]
var s = data[1:3]  # Span view: ["b", "c"]
s[0] = "X"         # Writes through to data

# StringSpan: view into UTF-8 text
var text = "Hello, World!"
var hi = text[codepoint=0:5]  # "Hello"
```

### Pointers

```mojo
from std.memory import Pointer

var data: List[Int] = [1, 2, 3]
var ptr = Pointer(to=data)

# Load SIMD vector
var v = data.unsafe_ptr().unsafe_load[width=4]()
```

---

## Python Integration

### Calling Python from Mojo

```mojo
from std.python import Python

def main() raises:
    var np = Python.import_module("numpy")
    var ar = np.arange(15).reshape(3, 5)
    print(ar)
    print(ar.shape)
```

### Conversion Traits

```mojo
# Mojo to Python
trait ConvertibleToPython:
    def to_python_object(var self) raises -> PythonObject

# Python to Mojo
trait ConvertibleFromPython:
    def __init__(out self, *, py: PythonObject) raises
```

---

## Quick Reference Cheat Sheets

### Variables

```mojo
var count = 0              # owned, mutable
var name: String = "Mojo"  # explicit type
ref view = data[0]         # reference, no copy
comptime PI = 3.14159      # compile-time const
```

### Operators

| Op | Meaning |
|----|---------|
| `+ - * /` | arithmetic |
| `// %` | floor divide, modulo |
| `**` | power |
| `== !=` | equality |
| `< <= > >=` | comparison (chainable) |
| `and or not` | logical (short-circuit) |
| `+= -=` | compound assign |

### Argument Conventions

| Convention | Owns? | Mutable? | Caller keeps? |
|------------|-------|----------|---------------|
| `imm` | no | no | yes |
| `mut` | no | yes | yes |
| `var` | yes | yes | yes, unless `^` |
| `ref` | no | parametric | yes |
| `out` | becomes it | yes | it is the result |
| `deinit` | consumes | yes | no |

### Lifecycle Methods

| Method | Purpose | Can Raise? |
|--------|---------|------------|
| `__init__(out self, ...)` | construct | Yes |
| `__init__(out self, *, copy: Self)` | copy | No |
| `__init__(out self, *, deinit move: Self)` | move | No |
| `__deinit__(deinit self)` | destroy | No |

### Transfer vs Copy

```mojo
# Copy (explicit)
var list2 = list1.copy()

# Transfer (^)
var list2 = list1^  # list1 uninitialized after
```

### Compile-Time

```mojo
comptime X = 10                    # constant
comptime for i in range(4): ...    # unrolled loop
comptime if condition: ...         # branch elimination
where size > 0 else "msg"          # constraint
```

### Types Quick Reference

| Type | Description |
|------|-------------|
| `Int` | Machine-width integer |
| `Float64` | Default floating point |
| `Bool` | `True` / `False` |
| `String` | UTF-8 text |
| `List[T]` | Growable sequence |
| `Dict[K, V]` | Hash map |
| `Array[T, n]` | Fixed-size, inline |
| `SIMD[dt, n]` | Vector type |
| `Optional[T]` | Value or None |
| `Span[T]` | Non-owning view |

---

## Performance Best Practices

### 1. Use `comptime` for Constants

```mojo
# GOOD: Computed once at compile time
comptime TABLE = build_lookup_table()

# BAD: Rebuilt every call
def get_value():
    var table = build_lookup_table()
```

### 2. Transfer Instead of Copy

```mojo
# GOOD: Transfer ownership
return local^

# BAD: Unnecessary copy
return local.copy()
```

### 3. Use References for Large Types

```mojo
# GOOD: Borrow, no copy
def process(data: List[Int]):
    ...

# BAD: Unnecessary ownership
def process(var data: List[Int]):
    ...
```

### 4. Parameterize for Compile-Time Optimization

```mojo
# GOOD: Compiler specializes for each size
struct Matrix[rows: Int, cols: Int]:
    ...

# BAD: Runtime overhead
struct Matrix:
    var rows: Int
    var cols: Int
```

### 5. Use SIMD for Vectorization

```mojo
# GOOD: Single instruction, multiple data
var sum = vector.sum()

# BAD: Scalar loop
var sum = 0.0
for i in range(len(vector)):
    sum += vector[i]
```

### 6. Avoid Implicit Copies of Large Types

```mojo
# Make large types explicitly Copyable, not ImplicitlyCopyable
struct LargeBuffer(Copyable):  # NOT ImplicitlyCopyable
    ...

# Forces explicit .copy() call, making cost visible
var copy = buffer.copy()
```

### 7. Use `@fieldwise_init` for Simple Types

```mojo
# GOOD: Auto-generate initializer
@fieldwise_init
struct Point:
    var x: Float64
    var y: Float64

# Manual initialization not needed
```

---

*Documentation compiled from Mojo v1.3 official documentation at mojolang.org*
