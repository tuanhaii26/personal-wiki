"""
Convert Harman HMS II.3 target to DF -1dB/octave target for HMS II.3.

Approach:
1. Read the Harman HMS II.3 without bass target (contains HMS II.3 HRTF shape)
2. Fit a linear regression in log2(f) space to estimate the overall tilt
3. Remove the tilt → extract HRTF shape residuals (peaks, dips, resonances)
4. Apply -1dB/octave tilt to the residuals
5. Output as CSV compatible with AutoEQ format

Limitation: This is an approximation. The Harman target includes preference-specific
shape modifications beyond just tilt. Without raw DF HRTF data for HMS II.3,
this is the best practical approach.
"""

import csv
import math
import os

# --- Configuration ---
TILT_DB_PER_OCTAVE = -1.0  # Target tilt: -1 dB per octave
REF_FREQ = 1000.0          # Reference frequency (0 dB point)

# File paths
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
HARMAN_FILE = os.path.join(SCRIPT_DIR, "target HMS II.3 Harman over-ear 2018 without bass.csv")
DF_5128_FILE = os.path.join(SCRIPT_DIR, "target Diffuse field 5128 -1dB per octave.csv")
OUTPUT_FILE = os.path.join(SCRIPT_DIR, "target Diffuse field HMS II.3 -1dB per octave.csv")


def read_csv(filepath):
    """Read frequency response CSV. Returns list of (freq, value) tuples."""
    data = []
    with open(filepath, 'r', encoding='utf-8') as f:
        reader = csv.reader(f)
        header = next(reader)  # Skip header
        for row in reader:
            if len(row) >= 2 and row[0].strip():
                freq = float(row[0])
                value = float(row[1])  # Use 'raw' column
                data.append((freq, value))
    return data


def linear_regression(x_vals, y_vals):
    """Simple linear regression: y = slope * x + intercept."""
    n = len(x_vals)
    sum_x = sum(x_vals)
    sum_y = sum(y_vals)
    sum_xy = sum(x * y for x, y in zip(x_vals, y_vals))
    sum_x2 = sum(x * x for x in x_vals)

    slope = (n * sum_xy - sum_x * sum_y) / (n * sum_x2 - sum_x ** 2)
    intercept = (sum_y - slope * sum_x) / n
    return slope, intercept


def tilt_value(freq, tilt_db_per_octave, ref_freq=1000.0):
    """Calculate the tilt value at a given frequency.
    
    tilt(f) = tilt_rate * log2(f / ref_freq)
    At ref_freq: tilt = 0 dB
    Each octave above: tilt changes by tilt_db_per_octave
    """
    return tilt_db_per_octave * math.log2(freq / ref_freq)


def main():
    # 1. Read the Harman HMS II.3 target
    print("Reading Harman HMS II.3 target...")
    harman_data = read_csv(HARMAN_FILE)
    print(f"  -> {len(harman_data)} frequency points")

    # 2. Read the DF 5128 target (for comparison/reference)
    print("Reading DF 5128 -1dB/octave target...")
    df_5128_data = read_csv(DF_5128_FILE)
    print(f"  -> {len(df_5128_data)} frequency points")

    # 3. Fit linear regression to Harman target in log2(f) space
    #    This estimates the overall "tilt" of the Harman target
    log2_freqs = [math.log2(f) for f, _ in harman_data]
    harman_values = [v for _, v in harman_data]

    harman_slope, harman_intercept = linear_regression(log2_freqs, harman_values)
    harman_tilt_per_octave = harman_slope  # dB per octave

    print(f"\nHarman target analysis:")
    print(f"  Estimated tilt: {harman_tilt_per_octave:.3f} dB/octave")
    print(f"  Intercept: {harman_intercept:.3f} dB")

    # 4. Similarly analyze the DF 5128 target for comparison
    df_5128_values = [v for _, v in df_5128_data]
    df_5128_slope, df_5128_intercept = linear_regression(log2_freqs, df_5128_values)
    print(f"\nDF 5128 target analysis:")
    print(f"  Estimated tilt: {df_5128_slope:.3f} dB/octave")
    print(f"  Intercept: {df_5128_intercept:.3f} dB")

    # 5. Generate the new DF HMS II.3 -1dB/octave target
    #    Method: Remove Harman's tilt from the Harman target (keeping HRTF shape),
    #    then apply the desired -1dB/octave tilt
    print(f"\nGenerating DF HMS II.3 target with {TILT_DB_PER_OCTAVE} dB/octave tilt...")

    output_data = []
    for freq, harman_val in harman_data:
        log2_f = math.log2(freq)

        # Remove the Harman tilt (detrend)
        harman_trend = harman_slope * log2_f + harman_intercept
        hrtf_residual = harman_val - harman_trend

        # Apply -1dB/octave tilt relative to 1kHz
        desired_tilt = tilt_value(freq, TILT_DB_PER_OCTAVE, REF_FREQ)

        # New target = HRTF shape + desired tilt
        new_value = hrtf_residual + desired_tilt

        output_data.append((freq, round(new_value, 2)))

    # 6. Normalize so that 1kHz ≈ 0 dB
    # Find the value closest to 1kHz
    closest_1k = min(output_data, key=lambda x: abs(x[0] - REF_FREQ))
    offset = closest_1k[1]
    output_data = [(f, round(v - offset, 2)) for f, v in output_data]

    print(f"  Normalization offset (1kHz): {offset:.2f} dB")

    # 7. Write output CSV
    with open(OUTPUT_FILE, 'w', newline='', encoding='utf-8') as f:
        writer = csv.writer(f)
        writer.writerow(['frequency', 'raw'])
        for freq, value in output_data:
            writer.writerow([f"{freq:.2f}", f"{value:.2f}"])
        # Add trailing empty line to match AutoEQ format
        f.write('\n')

    print(f"\n[OK] Output saved to: {OUTPUT_FILE}")
    print(f"   Format: frequency,raw (compatible with AutoEQ)")

    # 8. Print summary comparison at key frequencies
    key_freqs = [20, 100, 200, 500, 1000, 2000, 3000, 5000, 8000, 10000, 15000, 20000]
    print(f"\n{'Freq (Hz)':>10} | {'Harman HMS':>11} | {'DF 5128':>9} | {'DF HMS (new)':>13}")
    print("-" * 52)

    for target_f in key_freqs:
        # Find closest frequency point
        idx = min(range(len(harman_data)), key=lambda i: abs(harman_data[i][0] - target_f))
        actual_f = harman_data[idx][0]
        h_val = harman_data[idx][1]
        d_val = df_5128_data[idx][1] if idx < len(df_5128_data) else float('nan')
        n_val = output_data[idx][1]
        print(f"{actual_f:>10.1f} | {h_val:>10.2f}  | {d_val:>8.2f}  | {n_val:>12.2f}")


if __name__ == "__main__":
    main()
