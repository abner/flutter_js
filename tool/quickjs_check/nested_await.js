var __awaiter = function (thisArg, _arguments, P, generator) {
    function adopt(value) { return value instanceof P ? value : new P(function (resolve) { resolve(value); }); }
    return new (P || (P = Promise))(function (resolve, reject) {
        function fulfilled(value) { try { step(generator.next(value)); } catch (e) { reject(e); } }
        function rejected(value) { try { step(generator["throw"](value)); } catch (e) { reject(e); } }
        function step(result) { result.done ? resolve(result.value) : adopt(result.value).then(fulfilled, rejected); }
        step((generator = generator.apply(thisArg, _arguments || [])).next());
    });
};
function g(v) { return Promise.resolve(v); }
function f(a, b) { return a + b; }
function t() {
    return __awaiter(this, void 0, void 0, function* () {
        var log = [];
        try {
            log.push(f(yield g(1), 2));
            log.push({ m: yield g(3) }.m);
            log.push((yield g(4)) === 4);
            for (const x of yield g([5, 6])) log.push(x);
            for (const k in yield g({ p: 1 })) log.push(k);
        } catch (e) {
            log.push("caught " + e);
        } finally {
            log.push("fin");
        }
        return log.join(",");
    });
}
var result = "pending";
t().then(function (r) { result = r; }, function (e) { result = "rejected " + e; });
