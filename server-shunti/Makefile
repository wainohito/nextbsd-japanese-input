# nbime-shunti needs nothing but the base system. Run get-shunti.sh first.
CXXFLAGS += -O2 -std=c++17 -pthread
ENGINE = engine/engine.cpp engine/glide.cpp engine/glide_nn.cpp

nbime-shunti: nbime-shunti.cpp pos_classes.h $(ENGINE:.cpp=.o)
	$(CXX) $(CXXFLAGS) -Wall -o $@ nbime-shunti.cpp $(ENGINE:.cpp=.o) $(LDFLAGS)

engine/engine.o: engine/engine.cpp
	$(CXX) $(CXXFLAGS) -w -c -o $@ engine/engine.cpp
engine/glide.o: engine/glide.cpp
	$(CXX) $(CXXFLAGS) -w -c -o $@ engine/glide.cpp
engine/glide_nn.o: engine/glide_nn.cpp
	$(CXX) $(CXXFLAGS) -w -c -o $@ engine/glide_nn.cpp

# The engine's own check: its example gives what its author got.
check: $(ENGINE:.cpp=.o)
	$(CXX) $(CXXFLAGS) -w -o engine/example engine/example.cpp $(ENGINE:.cpp=.o)
	cd engine && ./example ../shunti/kkc_lex_clean.bin ../shunti/S9.bin ../shunti/kkc_variants_clean.tsv < readings.txt | diff - expected/S9.txt

clean:
	rm -f nbime-shunti engine/*.o engine/example
