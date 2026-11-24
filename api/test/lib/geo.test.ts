import { describe, expect, it } from 'vitest';
import { haversineM } from '../../src/lib/geo';

describe('haversineM', () => {
  it('is 0 for the same point and symmetric', () => {
    const p = { lat: 25.013, lng: 121.541 };
    expect(haversineM(p, p)).toBe(0);
    const q = { lat: 25.0135, lng: 121.5415 };
    expect(haversineM(p, q)).toBeCloseTo(haversineM(q, p), 9);
  });

  it('matches known distances', () => {
    // 0.001° latitude ≈ 111.2 m
    expect(haversineM({ lat: 25, lng: 121 }, { lat: 25.001, lng: 121 })).toBeCloseTo(111.2, 0);
    // Taipei 101 → Taipei Main Station ≈ 5.0 km
    expect(haversineM({ lat: 25.0339, lng: 121.5645 }, { lat: 25.0478, lng: 121.517 }) / 1000).toBeCloseTo(5.0, 0);
  });
});
