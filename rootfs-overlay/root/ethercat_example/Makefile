example: example.cpp slaves.c
	$(CROSS_COMPILE)$(CXX) $^ -std=c++11 -Wall -pedantic -I/opt/etherlab/include -L/opt/etherlab/lib -lpthread -lethercat -o $@

clean:
	rm -f *.o example
