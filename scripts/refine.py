"""Legal equal-footprint swaps that reduce the sum of signal half-perimeters."""
from collections import defaultdict
from random import Random

def refine(cells, locations, clocks, group):
    nets = defaultdict(set)
    buckets = defaultdict(list)
    for k,c in cells.items():
        for pins in c["connections"].values():
            for b in pins:
                if isinstance(b,int) and b not in clocks:
                    nets[b].add(k)
        _,_,w,h,_ = locations[k]
        if h == 1400:
            buckets[group(k),w].append(k)
    # A signal connected to multiple pins of the same cell needs only one center.
    incident = defaultdict(set)
    for b,keys in nets.items():
        if len(keys)>1:
            for k in keys:
                incident[k].add(b)

    def length(b):
        xs,ys = zip(*(centers[k] for k in nets[b]))
        return max(xs)-min(xs)+max(ys)-min(ys)
    centers = {k:(x+w//2,y+h//2) for k,(x,y,w,h,_) in locations.items()}
    costs = {b:length(b) for b in nets}
    history = [sum(costs.values())/1000]
    gen = Random(40)
    moves = 0
    for _ in range(8):
        for pool in buckets.values():
            gen.shuffle(pool)
            for a,b in zip(pool[::2],pool[1::2]):
                touched = incident[a]^incident[b]
                centers[a],centers[b] = centers[b],centers[a]
                trial = {n:length(n) for n in touched}
                if sum(trial.values()) < sum(costs[n] for n in touched):
                    locations[a],locations[b] = locations[b],locations[a]
                    costs.update(trial)
                    moves += 1
                else:
                    centers[a],centers[b] = centers[b],centers[a]
        history.append(round(sum(costs.values())/1000,3))
    return {"swaps":moves, "hpwl_um_by_pass":history,
            "reduction_percent":round(100*(1-history[-1]/history[0]),2)}

